# frozen_string_literal: true

require "tmpdir"
require "fileutils"

load File.expand_path("../bin/vep-lint", __dir__)

RSpec.describe VepLint::Runner do
  let(:root) { Dir.mktmpdir("vep-lint") }

  after { FileUtils.remove_entry(root) }

  def write(path, content)
    full = File.join(root, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
  end

  def agent(name: "model_agent", model: "sonnet", tools: "tools: Read, Grep", skills: "tdd-cycle", body: "Invoke `tdd-cycle` skill.")
    <<~MD
      ---
      name: #{name}
      model: #{model}
      description: Builds models
      skills: [#{skills}]
      #{tools}
      ---

      # Agent

      #{body}
    MD
  end

  def skill(name: "tdd-cycle", body: "# TDD Cycle\n")
    <<~MD
      ---
      name: #{name}
      description: Red, green, refactor. Use when writing specs.
      allowed-tools: Read
      ---

      #{body}
    MD
  end

  def rules
    described_class.new(root).offenses.map(&:rule)
  end

  before do
    write("agents/model-agent.md", agent)
    write("skills/tdd-cycle/SKILL.md", skill)
    write("README.md", "# Suite\n\nUse `@model_agent`. See [agents](agents/model-agent.md).\n")
  end

  it "reports nothing for a consistent repo" do
    expect(described_class.new(root).offenses).to be_empty
  end

  describe "skills" do
    it "flags a SKILL.md without frontmatter" do
      write("skills/tdd-cycle/SKILL.md", "# TDD Cycle\n")
      expect(rules).to include("skill-frontmatter")
    end

    it "flags a name that does not match the directory" do
      write("skills/tdd-cycle/SKILL.md", skill(name: "tdd"))
      expect(rules).to include("skill-frontmatter")
    end

    it "flags a loose file, which install.sh would never link" do
      write("skills/loose-skill.md", skill(name: "loose-skill"))
      expect(rules).to include("skill-structure")
    end

    it "flags a skill that no agent references" do
      write("skills/unused/SKILL.md", skill(name: "unused"))
      expect(rules).to include("orphan-skill")
    end
  end

  describe "agents" do
    it "flags allowed-tools, which subagents ignore" do
      write("agents/model-agent.md", agent(tools: "allowed-tools: Read, Grep"))
      expect(rules).to include("agent-frontmatter")
    end

    it "flags a pinned model ID" do
      write("agents/model-agent.md", agent(model: "claude-sonnet-4-6"))
      expect(rules).to include("agent-frontmatter")
    end

    it "flags a name that does not match the filename" do
      write("agents/model-agent.md", agent(name: "models_agent"))
      expect(rules).to include("agent-frontmatter")
    end

    it "flags a declared skill that does not exist" do
      write("agents/model-agent.md", agent(skills: "tdd-cycle, missing-skill"))
      expect(rules).to include("agent-skills")
    end

    it "flags a preloaded skill the agent body never mentions" do
      write("agents/model-agent.md", agent(body: "No workflow step here."))
      expect(rules).to include("agent-skills")
    end
  end

  describe "references" do
    it "flags an @agent that does not exist" do
      write("README.md", "Ask `@ghost_agent`.\n")
      expect(rules).to include("unknown-agent")
    end

    it "flags a skill reference that does not exist" do
      write("README.md", "Load the `ghost-pattern` skill from skills/ghost-pattern/SKILL.md.\n")
      expect(rules.count("unknown-skill")).to eq(2)
    end

    it "flags a broken relative link" do
      write("README.md", "See [guide](MISSING.md).\n")
      expect(rules).to include("broken-link")
    end

    it "ignores links inside code fences and external links" do
      write("README.md", "[site](https://example.com)\n\n```\n[guide](MISSING.md)\n```\n")
      expect(rules).not_to include("broken-link")
    end
  end

  describe "counts" do
    it "flags a total that differs from the files on disk" do
      write("README.md", "This suite ships 41 agents and 56 skills.\n")
      expect(rules.count("count")).to eq(2)
    end

    it "accepts the real totals" do
      write("README.md", "Available Agents (1 total), Skills (1 total).\n")
      expect(rules).not_to include("count")
    end
  end

  describe "banned patterns" do
    def skill_with(code)
      write("skills/tdd-cycle/SKILL.md", skill(body: "```ruby\n#{code}\n```\n"))
    end

    it "flags stale API usage in example code" do
      skill_with("expect(result.data).to be_a(User)")
      expect(rules).to include("banned-pattern")
    end

    it "flags a side-effect callback" do
      skill_with("after_create_commit :send_notification")
      expect(rules).to include("banned-pattern")
    end

    it "allows the pattern when it is shown as the wrong way" do
      skill_with("# ❌ WRONG\nexpect(result.data).to be_a(User)\n# ✅ CORRECT\nexpect(result.value!).to be_a(User)")
      expect(rules).not_to include("banned-pattern")
    end

    it "flags the pattern again once the example switches to the right way" do
      skill_with("# ❌ WRONG\nfoo\n# ✅ CORRECT\nexpect(result.data).to be_a(User)")
      expect(rules).to include("banned-pattern")
    end

    it "allows prose that contrasts the right and wrong form" do
      write("skills/tdd-cycle/SKILL.md", skill(body: "Use `spec/requests/`, not `spec/controllers/`.\n"))
      expect(rules).not_to include("banned-pattern")
    end

    it "does not let a soft word in a comment excuse the rest of a code block" do
      skill_with("# does not matter\nexpect(result.data).to be_a(User)")
      expect(rules).to include("banned-pattern")
    end

    it "allows a line carrying the ignore marker" do
      write("skills/tdd-cycle/SKILL.md", skill(body: "Legacy `result.data` here. <!-- vep-lint:ignore -->\n"))
      expect(rules).not_to include("banned-pattern")
    end
  end

  describe "command line" do
    let(:bin) { File.expand_path("../bin/vep-lint", __dir__) }

    it "exits 0 when the repo is clean" do
      expect(system(bin, root, out: File::NULL)).to be(true)
    end

    it "exits 1 and prints path:line for each offense" do
      write("README.md", "Ask `@ghost_agent`.\n")
      output = IO.popen([bin, root], &:read)
      expect($?.exitstatus).to eq(1)
      expect(output).to include("README.md:1: [unknown-agent]")
    end
  end
end
