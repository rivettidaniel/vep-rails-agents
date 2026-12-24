---
name: multi-tenancy
description: Row-level multi-tenancy in Rails with an account_id column, Current.account, tenant-scoped queries, Pundit scopes and isolation specs. Use when building a SaaS where each customer (account, organization, workspace, team) must only see its own data, when adding account_id to a model, when the user mentions tenants, tenant isolation, current_account, data leaking between customers, or cross-account access (IDOR).
allowed-tools: Read, Write, Edit, Bash, Glob, Grep
---

# Multi-Tenancy (Row-Level)

## Overview

Every tenant-owned row carries an `account_id`, and every query starts from the current account. One database, one schema.

- **Isolation is a data-access rule, not a filter added at the end** — reach records through `current_account.projects`, never through `Project.find`
- **The tenant is resolved once per request** from the authenticated user, never from params
- **Layers below the controller receive the account explicitly** — services, queries and jobs take `account:` as an argument
- **Isolation is tested** — every tenant-owned resource has a spec proving another account cannot read or change it

```
Request → authenticate → current_account → current_account.projects.find(id)
                                                      │
                               other account's id →  404 (not 403: do not confirm it exists)
```

Schema-per-tenant (Apartment-style) is not the default: migrations run once per tenant, connection pooling gets harder, and cross-tenant reporting needs unions. Choose it only when a contract requires physical separation.

## When to Use

| Scenario | Use this skill? |
|----------|-----------------|
| SaaS where customers share one database | Yes |
| Adding a model that belongs to an account / organization / workspace | Yes |
| Auditing for cross-account access (IDOR) | Yes |
| Global reference data (countries, plans, currencies) | No — no `account_id`, readable by everyone |
| Per-user ownership only (`user.posts`), no shared account | No — use `authorization-pundit` |
| Role checks inside one account (admin vs member) | No — use `authorization-pundit` |

## Workflow Checklist

```
Multi-Tenancy Implementation:
- [ ] Step 1: Write the isolation spec first (RED)
- [ ] Step 2: Migration — account_id NOT NULL, FK, composite indexes
- [ ] Step 3: Model — belongs_to :account, uniqueness scoped to the account
- [ ] Step 4: Resolve the tenant once — current_account + Current.account
- [ ] Step 5: Controllers — always query through current_account
- [ ] Step 6: Pundit — scope and record checks compare account_id
- [ ] Step 7: Services and queries take account: explicitly
- [ ] Step 8: Jobs and mailers receive the account as an argument
- [ ] Step 9: Cache keys and stream names include the account
- [ ] Step 10: Isolation spec passes (GREEN)
```

## Step 1: Isolation Spec First

Write the cross-tenant spec before the feature. It fails first for the right reason, and it is the regression test for the whole class of bug.

```ruby
# spec/requests/projects_spec.rb
require "rails_helper"

RSpec.describe "Projects", type: :request do
  let(:account)       { create(:account) }
  let(:user)          { create(:user, account: account) }
  let(:other_account) { create(:account) }

  before { sign_in user }

  describe "GET /projects" do
    it "lists only the current account's projects" do
      create(:project, account: account, name: "Ours")
      create(:project, account: other_account, name: "Theirs")

      get projects_path

      expect(response.body).to include("Ours")
      expect(response.body).not_to include("Theirs")
    end
  end

  describe "GET /projects/:id" do
    it "returns 404 for another account's project" do
      foreign = create(:project, account: other_account)

      get project_path(foreign)

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /projects" do
    it "ignores an account_id sent in params" do
      post projects_path, params: { project: { name: "New", account_id: other_account.id } }

      expect(Project.find_by!(name: "New").account).to eq(account)
    end
  end

  describe "PATCH /projects/:id" do
    it "does not update another account's project" do
      foreign = create(:project, account: other_account, name: "Theirs")

      patch project_path(foreign), params: { project: { name: "Hacked" } }

      expect(response).to have_http_status(:not_found)
      expect(foreign.reload.name).to eq("Theirs")
    end
  end
end
```

For query objects and policy scopes, reuse the `"tenant isolated"` shared example from the `rails-architecture` skill (`reference/testing-strategy.md`).

## Step 2: Migration

New table:

```ruby
class CreateProjects < ActiveRecord::Migration[8.1]
  def change
    create_table :projects do |t|
      t.references :account, null: false, foreign_key: true
      t.string :name, null: false
      t.datetime :archived_at
      t.timestamps
    end

    # Uniqueness is per account, and the index serves "this account's projects by name"
    add_index :projects, [:account_id, :name], unique: true
  end
end
```

Index rule: tenant-scoped queries filter by `account_id` first, so put `account_id` first in composite indexes (`[:account_id, :status]`, `[:account_id, :created_at]`).

Adding `account_id` to an existing table with data is a three-step, zero-downtime change. See `database-migrations` and `data-migrations`:

1. Add the column nullable, with the index built concurrently
2. Backfill in batches (`find_in_batches`) in a data migration
3. Add the foreign key and `NOT NULL` once every row has a value

```ruby
class AddAccountToInvoices < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_reference :invoices, :account, null: true, index: { algorithm: :concurrently }
  end
end
```

## Step 3: Model

```ruby
# app/models/concerns/account_owned.rb
module AccountOwned
  extend ActiveSupport::Concern

  included do
    belongs_to :account
  end
end

# app/models/project.rb
class Project < ApplicationRecord
  include AccountOwned

  has_many :tasks, dependent: :destroy

  validates :name, presence: true, uniqueness: { scope: :account_id }
end

# app/models/account.rb
class Account < ApplicationRecord
  has_many :users, dependent: :destroy
  has_many :projects, dependent: :destroy
end
```

Associations between tenant-owned models must stay inside one account. Validate it, because a foreign key alone accepts a project from another account:

```ruby
class Task < ApplicationRecord
  include AccountOwned

  belongs_to :project

  validate :project_in_same_account

  private

  def project_in_same_account
    return if project.nil? || project.account_id == account_id

    errors.add(:project, :invalid)
  end
end
```

Do not use `default_scope` for tenancy. See Anti-Patterns.

## Step 4: Resolve the Tenant Once

```ruby
# app/models/current.rb
class Current < ActiveSupport::CurrentAttributes
  # Rails 8 auth generator: keep its `attribute :session` and delegated `user`, add only :account
  attribute :user, :account
end

# app/controllers/application_controller.rb
class ApplicationController < ActionController::Base
  include Pundit::Authorization

  before_action :authenticate_user! # Devise. Rails 8 generator: `include Authentication` instead
  before_action :set_current_attributes

  helper_method :current_account

  private

  def current_account
    @current_account ||= current_user&.account
  end

  def set_current_attributes
    Current.user    = current_user # drop this line with the Rails 8 generator (it comes from Current.session)
    Current.account = current_account
  end
end
```

The account comes from the authenticated user. If users can belong to several accounts, resolve it from the subdomain or path and confirm membership:

```ruby
def current_account
  @current_account ||= current_user&.accounts&.find_by!(slug: request.subdomain)
end
```

`find_by!` on the user's own accounts returns 404 for an account the user is not a member of. In this setup there is no single `user.account_id`: the Step 6 policies must compare against the resolved account (pass user and account through `pundit_user`).

`Current.account` is for cross-cutting concerns that cannot take an argument: log tags, audit records, view helpers. It is not how services find the tenant (Step 7).

## Step 5: Controllers

```ruby
class ProjectsController < ApplicationController
  before_action :set_project, only: %i[show edit update destroy]

  def index
    authorize Project
    @projects = policy_scope(current_account.projects).order(:name)
                                                      .paginate(page: params[:page], per_page: 25)
  end

  def show
    authorize @project
  end

  def create
    @project = current_account.projects.build(project_params)
    authorize @project

    if @project.save
      redirect_to @project, notice: t(".created")
    else
      render :new, status: :unprocessable_entity
    end
  end

  private

  def set_project
    @project = current_account.projects.find(params[:id])
  end

  def project_params
    params.require(:project).permit(:name) # never :account_id
  end
end
```

```ruby
# ❌ NEVER — finds any account's record; isolation now depends on remembering authorize
@project = Project.find(params[:id])

# ❌ NEVER — the tenant comes from the client
@project = Project.new(project_params.merge(account_id: params[:account_id]))

# ✅ ALWAYS — the association scopes the lookup and sets account_id on build
@project = current_account.projects.find(params[:id])
@project = current_account.projects.build(project_params)
```

Nested resources follow the chain from the account: `current_account.projects.find(params[:project_id]).tasks.find(params[:id])`. When building, set the account too, because the chain only sets `project_id`: `project.tasks.build(task_params.merge(account: current_account))`.

## Step 6: Pundit

The association lookup is the first barrier and the policy is the second. Keep both: a policy check still protects records reached another way (a job, an admin screen, a future refactor).

```ruby
class ProjectPolicy < ApplicationPolicy
  def index?   = user.present?
  def show?    = same_account?
  def create?  = same_account?
  def update?  = same_account?
  def destroy? = same_account? && user&.admin?

  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user

      scope.where(account_id: user.account_id)
    end
  end

  private

  def same_account?
    user.present? && record.account_id == user.account_id
  end
end
```

```ruby
# spec/policies/project_policy_spec.rb
RSpec.describe ProjectPolicy do
  subject { described_class.new(user, project) }

  let(:user)    { create(:user) }
  let(:project) { create(:project, account: user.account) }

  it { is_expected.to permit_action(:show) }

  context "when the project belongs to another account" do
    let(:project) { create(:project) }

    it { is_expected.to forbid_actions([:show, :update, :destroy]) }
  end

  describe "Scope" do
    it "returns only the user's account records" do
      own = create(:project, account: user.account)
      create(:project) # belongs to another account

      expect(described_class::Scope.new(user, Project).resolve).to contain_exactly(own)
    end
  end
end
```

## Step 7: Services and Queries Take the Account

Pass `account:` in. A service that reads `Current.account` has a hidden input: it breaks in jobs, the console and specs, where nothing set it.

```ruby
module Projects
  class ArchiveService < ApplicationService
    def initialize(account:, project_id:)
      @account = account
      @project_id = project_id
    end

    def call
      project = account.projects.find_by(id: project_id)
      return Failure(:not_found) unless project

      project.update!(archived_at: Time.current)
      Success(project)
    rescue ActiveRecord::RecordInvalid => e
      Failure(e.message)
    end

    private

    attr_reader :account, :project_id
  end
end

# Controller
result = Projects::ArchiveService.call(account: current_account, project_id: params[:id])
```

```ruby
# app/queries/projects/active_query.rb
module Projects
  class ActiveQuery
    def initialize(account:)
      @account = account
    end

    def call
      @account.projects.where(archived_at: nil).order(:name)
    end
  end
end
```

## Step 8: Jobs and Mailers

`Current` is reset between jobs, so a job never inherits the request's tenant. Pass the account id (or the id of a record that knows its account) as an argument.

```ruby
class Accounts::WeeklyDigestJob < ApplicationJob
  queue_as :default

  def perform(account_id)
    account = Account.find(account_id)

    Current.set(account: account) do
      account.users.find_each do |user|
        DigestMailer.weekly(user).deliver_now
      end
    end
  end
end

# Enqueue from the controller, with the tenant explicit
Accounts::WeeklyDigestJob.perform_later(current_account.id)
```

`Current.set` with a block restores the previous value afterwards, so the tenant cannot leak into the next job on the same thread.

A scheduled job that covers every tenant enqueues one job per account instead of looping inline. See `job-fan-out-pattern`:

```ruby
class WeeklyDigestSchedulerJob < ApplicationJob
  def perform
    Account.find_each { |account| Accounts::WeeklyDigestJob.perform_later(account.id) }
  end
end
```

## Step 9: Caching and Broadcasts

A cache key or stream name without the account is shared by every tenant.

```ruby
# ❌ WRONG — one cached value served to all accounts
Rails.cache.fetch("dashboard/stats", expires_in: 10.minutes) { stats }

# ✅ CORRECT — the account is part of the key
Rails.cache.fetch([account, "dashboard/stats"], expires_in: 10.minutes) do
  Dashboard::StatsQuery.new(account: account).call
end
```

```erb
<%# Fragment cache and Turbo stream are both scoped to the account %>
<%= turbo_stream_from current_account, :projects %>

<% cache [current_account, project] do %>
  <%= render project %>
<% end %>
```

```ruby
# Controller, after a successful save
@project.broadcast_prepend_to(@project.account, :projects)
```

## Anti-Patterns to Avoid

1. **`default_scope { where(account: Current.account) }`** — hides the rule, silently returns nothing when `Current.account` is nil (jobs, console), returns every tenant's rows if written as `where(...) if Current.account`, and needs `unscoped` to escape, which also drops other scopes
2. **`Model.find(params[:id])` on a tenant-owned model** — the classic IDOR; start from `current_account`
3. **Permitting `account_id` in strong params** — the client chooses the tenant
4. **Uniqueness without `scope: :account_id`** — one customer's data blocks another's, and the error message leaks that the value exists
5. **Reading `Current.account` in models, services or jobs** — hidden dependency; pass `account:` instead
6. **Returning 403 for another account's record** — confirms the record exists; return 404
7. **Global cache keys and stream names** — data served across tenants
8. **Associations across accounts** — a task pointing at another account's project; validate that both share `account_id`
9. **Only testing the happy path** — without a cross-tenant spec, isolation is an assumption

## Hardening (Optional)

- **PostgreSQL Row-Level Security** — the database rejects cross-tenant rows even when application code forgets the scope. Worth it for regulated data; it adds a session variable to every connection.
- **Composite foreign keys** (Rails 7.1+) — enforce at the database level that a child row and its parent share the same `account_id`.
- **Admin and support tooling** — cross-account access goes through a separate namespace with its own policies and an audit log, never through a flag that disables scoping.

## Checklist

- [ ] Every tenant-owned table has `account_id NOT NULL` with a foreign key
- [ ] Composite indexes start with `account_id`
- [ ] Uniqueness validations and unique indexes are scoped to the account
- [ ] Controllers reach records through `current_account`, never `Model.find`
- [ ] `account_id` is not in any strong params list
- [ ] Policy scope filters by `account_id`; record checks compare `account_id`
- [ ] Services, queries and jobs receive `account:` explicitly
- [ ] Cache keys and Turbo stream names include the account
- [ ] Request spec: another account's record returns 404 on show, update and destroy
- [ ] Query and policy scope specs include the `"tenant isolated"` shared example

## Related Skills

| Skill | Use When |
|-------|----------|
| `authorization-pundit` | Roles and permissions inside one account |
| `rails-controller` | Controller template that builds through `current_account` |
| `rails-query-object` | Query objects that take `account:` |
| `database-migrations` | Adding `account_id`, concurrent indexes, safe constraints |
| `data-migrations` | Backfilling `account_id` on existing rows |
| `memoization-patterns` | `Current` attributes and request-scoped values |
| `job-fan-out-pattern` | One scheduler job enqueuing a job per account |
| `caching-strategies` | Cache keys and invalidation per account |
| `rails-concern` | Extracting `AccountOwned` and similar shared behavior |
