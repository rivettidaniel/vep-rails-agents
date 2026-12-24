---
name: parallel-execution-patterns
description: Parallel execution patterns, dependency analysis, and wave-based orchestration for dispatching multiple agents in one message. Use when planning /vep-wave tasks, splitting a feature into independent tasks, or deciding what can run simultaneously.
allowed-tools: Read, Glob, Grep
---

# Parallel Execution Patterns

## Overview

Parallel execution reduces development time by 40-60% by identifying and executing independent tasks simultaneously.

**Key Principle:** To execute in parallel, call ALL agents in ONE message.

---

## 🤖 Available Agents for Parallel Execution

**Use these specific agents in your parallel execution plans:**

### Data Layer
- `@migration_agent` - Database migrations (safe, reversible)
- `@model_agent` - ActiveRecord models (validations, associations, scopes)

### Business Logic
- `@service_agent` - Service Objects (Dry::Monads Result pattern)
- `@query_agent` - Query Objects (complex database queries)
- `@form_agent` - Form Objects (multi-model forms)
- `@command_agent` - Command Pattern (undo/redo operations)

### Design Patterns
- `@builder_agent` - Builder Pattern (complex object construction)
- `@strategy_agent` - Strategy Pattern (interchangeable algorithms)
- `@template_method_agent` - Template Method (workflow with hooks)
- `@state_agent` - State Pattern (state machines)
- `@chain_of_responsibility_agent` - Chain of Responsibility (pipelines)
- `@factory_method_agent` - Factory Method (polymorphic creation)
- `@event_dispatcher_agent` - Event Dispatcher (3+ side effects)

### Presentation Layer
- `@controller_agent` - Thin RESTful controllers
- `@presenter_agent` - Presenters/Decorators (view logic)
- `@view_component_agent` - ViewComponents (reusable UI)
- `@turbo_agent` - Turbo Streams (real-time updates)
- `@stimulus_agent` - Stimulus controllers (JS interactivity)
- `@tailwind_agent` - Tailwind CSS styling

### Authorization & Background
- `@policy_agent` - Pundit policies (authorization)
- `@job_agent` - Background jobs (async processing)
- `@mailer_agent` - Action Mailers (email templates)

### Testing & Quality
- `@tdd_red_agent` - Write failing tests FIRST (RED phase)
- `@rspec_agent` - RSpec tests (all types)
- `@tdd_refactoring_agent` - Refactor while keeping tests green
- `@lint_agent` - RuboCop style fixes
- `@review_agent` - Code quality review (SOLID, patterns)
- `@security_agent` - Security audit (Brakeman, vulnerabilities)

### Architecture & Distributed Systems
- `@packwerk_agent` - Package boundaries (modularization)
- `@outbox_agent` - Transactional Outbox (atomic DB write + event publish)
- `@idempotency_agent` - Idempotency keys (payments, webhooks, retries)
- `@kafka_agent` - Kafka producers/consumers (Karafka)
- `@read_model_agent` - Read models / CQRS (materialized views)
- `@event_sourcing_agent` - Event Sourcing (RailsEventStore)

### Support
- `@gem_agent` - Gemfile changes (run alone — Gemfile.lock conflicts)
- `@implementation_agent` - General implementation tasks

**Not for wave dispatch:** `@senior_developer_vep` and `@senior_qa_reviewer_vep` are single-agent
alternatives to the VEP flow (they do not delegate). Orchestration is done by `/vep-wave`.

---

## Core Concepts

### The Parallelism Rule

❌ **Sequential (Slow):**
```
Message 1: Agent A
[wait]
Message 2: Agent B
[wait]
Message 3: Agent C
```
Time: A + B + C

✅ **Parallel (Fast):**
```
One Message:
1. Agent A
2. Agent B
3. Agent C
```
Time: max(A, B, C)

---

## Dependency Analysis

### Types of Dependencies

1. **Data Dependency:** Task B needs output from Task A
   - Example: Model needs migration to run first
   - Solution: Sequential execution (A → B)

2. **Logical Dependency:** Task B logically follows Task A
   - Example: Implementation comes after its failing specs (RED → GREEN)
   - Solution: Sequential execution (A → B)

3. **Resource Dependency:** Tasks compete for same resource
   - Example: Two migrations modifying same table
   - Solution: Sequential execution

4. **No Dependency:** Tasks are completely independent
   - Example: Creating different models
   - Solution: **Parallel execution** ⚡

### Dependency Analysis Template

```markdown
## Task Dependencies

| Task | Description | Requires | Blocks | Independent With | Time |
|------|-------------|----------|--------|------------------|------|
| A | Create User and Product migrations | None | B, C | None | 45m |
| B | Create User model | A | D | C | 1h |
| C | Create Product model | A | D | B | 1h |
| D | Create UserService | B, C | None | None | 2h |

## Wave Grouping

**Wave 1 (One task - 45m):**
- Task A (all the migrations, one agent)
Duration: 45m

**Wave 2 (Parallel - 1h):**
- Task B (User model) ↘
- Task C (Product model) → Execute simultaneously
Duration: max(1h, 1h) = 1h

**Wave 3 (Sequential - 2h):**
- Task D (UserService)
Duration: 2h

**Time Comparison:**
- Sequential: 45m + 1h + 1h + 2h = 4h 45m
- Parallel: 45m + 1h + 2h = 3h 45m
- **Savings: 21%**
```

---

## Pattern Library

### Pattern 1: Database Layer (One Agent)

**Scenario:** Creating several tables

```
One task, not one per table:

@migration_agent - CreateUsers, CreateCategories, CreateProducts (in this order)
   - users: email, password_digest, timestamps
   - categories: name, slug, timestamps
   - products: name, price_cents, category reference, timestamps
```

**Never split migrations between parallel agents**, even for unrelated tables: they share one database and one `db/schema.rb`, so they can generate the same version, hit `ConcurrentMigrationError` or overwrite each other's schema dump.

---

### Pattern 2: Model Layer Parallelism

**Scenario:** Creating models after migrations are complete

```ruby
# After migrations are done, create models in parallel
Execute in parallel:

1. @model_agent - User model:
   - has_secure_password
   - validates :email, presence: true

2. @model_agent - Product model:
   - validates :name, presence: true
   - monetize :price_cents

3. @model_agent - Category model:
   - validates :name, presence: true
   - friendly_id :name

All models are independent, execute simultaneously.
```

**When to Use:** Models that don't call each other's methods

**Time Savings:** 3 tasks × 1h = 3h → 1h parallel = **67% faster**

---

### Pattern 3: Service Layer Parallelism

**Scenario:** Creating services that don't call each other

```ruby
# Independent services (no cross-calls)
Execute in parallel:

1. @service_agent - Users::CreateService
   - Validates user data
   - Creates user
   - Returns Success(user) or Failure (the controller sends the welcome email)

2. @service_agent - Products::PublishService
   - Validates product data
   - Publishes product
   - Returns Success(product) or Failure (the controller notifies the admin)

3. @service_agent - Orders::CalculateShippingService
   - Calculates shipping cost
   - Returns Money object

All services are independent, execute simultaneously.
```

**When to Use:** Services in different domains

**Time Savings:** 3 tasks × 2h = 6h → 2h parallel = **67% faster**

⚠️ **Warning:** If UserService calls ProductService, they must be sequential.

---

### Pattern 4: Controller Layer Parallelism

**Scenario:** Creating controllers for different resources

```ruby
# Independent controllers
Execute in parallel:

1. @controller_agent - UsersController
   - CRUD actions
   - Strong parameters
   - Authorization

2. @controller_agent - ProductsController
   - CRUD actions
   - Strong parameters
   - Authorization

3. @controller_agent - OrdersController
   - CRUD actions
   - Strong parameters
   - Authorization

All controllers are independent, execute simultaneously.
```

**When to Use:** RESTful controllers for different resources

**Time Savings:** 3 tasks × 1.5h = 4.5h → 1.5h parallel = **67% faster**

---

### Pattern 5: View Layer Parallelism

**Scenario:** Creating ViewComponents

```ruby
# Independent UI components
Execute in parallel:

1. @view_component_agent - ButtonComponent
   - Variants: primary, secondary, outline
   - Sizes: small, medium, large
   - Tailwind styling

2. @view_component_agent - CardComponent
   - Header, body, footer slots
   - Shadow variants
   - Responsive design

3. @view_component_agent - ModalComponent
   - Open/close functionality
   - Backdrop
   - Stimulus controller

4. @view_component_agent - AlertComponent
   - Types: success, error, warning, info
   - Dismissible option

All components are independent, execute simultaneously.
```

**When to Use:** Components that don't nest or reference each other

**Time Savings:** 4 tasks × 1h = 4h → 1h parallel = **75% faster**

---

### Pattern 6: Test Layer Parallelism

**Scenario:** Writing tests for different files

```ruby
# Independent test files
Execute in parallel:

1. @tdd_red_agent - User model specs:
   - Validation tests
   - Association tests
   - Method tests

2. @tdd_red_agent - Product model specs:
   - Validation tests
   - Association tests
   - Scope tests

3. @tdd_red_agent - Order model specs:
   - Validation tests
   - Association tests
   - State machine tests

4. @tdd_red_agent - UserService specs:
   - Success cases
   - Failure cases
   - Edge cases

All test files are independent, execute simultaneously.
```

**When to Use:** Always (tests are inherently parallelizable)

**Time Savings:** 4 tasks × 45m = 3h → 45m parallel = **75% faster**

---

### Pattern 7: QA Review Parallelism

**Scenario:** Comprehensive code review

```ruby
Run QA review in PARALLEL:

1. @security_agent - Security audit:
   - Brakeman scan
   - SQL injection check
   - XSS vulnerability check
   - CSRF protection
   - Authorization checks

2. @review_agent - Code quality:
   - SOLID principles
   - Design patterns
   - DRY violations
   - Code complexity

3. @rspec_agent - Test coverage:
   - Coverage percentage
   - Missing specs
   - Test quality

(@lint_agent edits files, so it runs before this, in Wave 5.)

All reviews are independent, execute simultaneously.
Consolidate findings into single report.
```

**When to Use:** Before merging any PR

**Time Savings:** 3 tasks × 30m = 1.5h → 30m parallel = **67% faster**

---

### Pattern 8: Multi-Wave Feature Implementation

**Scenario:** Implementing complete feature with dependencies

```ruby
# User Authentication Feature (same waves as /vep-feature, max 10 tasks per wave)

WAVE 1 - RED (Parallel):
1. @tdd_red_agent - User and Session model specs
2. @tdd_red_agent - Auth::LoginService specs
3. @tdd_red_agent - Request specs for sessions and users
4. @tdd_red_agent - UserPolicy specs
5. @tdd_red_agent - Component specs

WAVE 2 - Foundation (depends_on sets the order inside the wave):
1. @gem_agent - Add bcrypt to Gemfile (alone, before the rest)
2. @migration_agent - AddAuthToUsers and CreateSessions (one task for all migrations)
3. @model_agent - User model (depends_on 1 and 2)
4. @model_agent - Session model (depends_on 2)

WAVE 3 - Business Logic (Parallel):
1. @service_agent - Auth::LoginService
2. @policy_agent - UserPolicy

WAVE 4 - Interface (Parallel):
1. @controller_agent - SessionsController
2. @controller_agent - UsersController
3. @view_component_agent - LoginFormComponent
4. @view_component_agent - RegistrationFormComponent
5. @stimulus_agent - form-validation-controller

WAVE 5 - Refactor (Sequential):
1. @tdd_refactoring_agent
2. @lint_agent

WAVE 6 - QA (Parallel):
1. @review_agent
2. @security_agent
3. @rspec_agent
```

---

## Decision Tree: Parallel or Sequential?

```
                    START
                      ↓
          ┌───────────────────────┐
          │ Does Task B need      │
          │ output from Task A?   │
          └───────────┬───────────┘
                      |
        ┌─────────────┴─────────────┐
        │                           │
       YES                         NO
        │                           │
        ↓                           ↓
   SEQUENTIAL                  ┌─────────────────────┐
   A → B                        │ Do they modify      │
                                │ same code/file?     │
                                └──────────┬──────────┘
                                           |
                             ┌─────────────┴─────────────┐
                             │                           │
                            YES                         NO
                             │                           │
                             ↓                           ↓
                        SEQUENTIAL                   PARALLEL
                        A → B                        A ║ B
                                                     (simultaneously)
```

---

## Time Calculation Formulas

### Sequential Time
```
T_sequential = T₁ + T₂ + T₃ + ... + Tₙ
```

Example: 1h + 2h + 1.5h + 3h = 7.5h

### Parallel Time (Single Wave)
```
T_parallel = max(T₁, T₂, T₃, ..., Tₙ)
```

Example: max(1h, 2h, 1.5h, 3h) = 3h

### Multi-Wave Parallel Time
```
T_total = T_wave1 + T_wave2 + ... + T_waveN

where T_waveN = max(tasks in waveN)
```

Example:
- Wave 1: max(1h, 1h, 1h) = 1h
- Wave 2: max(2h, 2h) = 2h
- Wave 3: 3h (single task)
- Total: 1h + 2h + 3h = 6h

### Savings Percentage
```
Savings = ((T_sequential - T_parallel) / T_sequential) × 100%
```

Example:
```
Sequential: 12h
Parallel: 7h
Savings: ((12 - 7) / 12) × 100% = 41.67%
```

---

## Common Dependency Patterns

### Pattern: Parent → Child (Sequential)

```
Migration: CreateUsers
         ↓
Migration: CreateProducts (has user_id foreign key)
```

**Must be sequential** because products table needs users table to exist for foreign key. One `@migration_agent` task creates both, in this order.

### Pattern: Independent Resources (Parallel)

```
Service: Users::CreateService      ↘
Service: Products::CreateService   → All parallel
Service: Categories::CreateService ↗
```

**Can be parallel** because none calls another. Migrations are the exception: always one task (Pattern 1).

### Pattern: Base → Extension (Sequential)

```
Concern: Authenticatable
         ↓
Model: User (includes Authenticatable)
```

**Must be sequential** because the model includes the concern, so the concern must exist first.

### Pattern: Siblings (Parallel)

```
Model: User     ↘
Model: Product  → All parallel (independent siblings)
Model: Category ↗
```

**Can be parallel** because they don't reference each other.

---

## Wave Grouping Strategies

In a VEP plan these strategies only order the implementation (Waves 2-4). Wave 1 is always RED (failing specs), Wave 5 is refactor + lint and Wave 6 is QA. Max 10 tasks per wave. See `/vep-feature`.

### Strategy 1: By Layer

Group tasks by architectural layer:

```
WAVE 1: Data Layer (all migrations, one agent)
WAVE 2: Model Layer (models, concerns)
WAVE 3: Logic Layer (services, queries)
WAVE 4: Presentation Layer (controllers, views)
WAVE 5: Async Layer (jobs, mailers)
```

**Pros:**
- Clear separation
- Easy to understand
- Natural dependencies

**Cons:**
- May not maximize parallelism within layers

### Strategy 2: By Feature Slice

Group by vertical feature slices:

```
WAVE 1: User Feature (migration → model → controller → view)
WAVE 2: Product Feature (migration → model → controller → view)
WAVE 3: Order Feature (migration → model → controller → view)
```

**Pros:**
- Features are complete units
- Can deploy incrementally
- Clear feature boundaries

**Cons:**
- Less parallel than layer approach

### Strategy 3: Hybrid (Recommended)

Combine both approaches:

```
WAVE 1: All Migrations (one task, one agent)
├─ User migration
├─ Product migration
└─ Order migration

WAVE 2: All Models (parallel within wave)
├─ User model
├─ Product model
└─ Order model

WAVE 3: Services by dependency
├─ ProductService (no deps)
└─ OrderService (needs ProductService) → Sequential

WAVE 4: All Controllers (parallel)
├─ UsersController
├─ ProductsController
└─ OrdersController
```

**Pros:**
- Maximizes parallelism
- Respects dependencies
- Best time savings

**Cons:**
- Requires careful dependency analysis

---

## Verification Patterns

### After Each Wave

```bash
# Verify all agents completed
git status  # Should show new files

# Run each task's <verification>. After Wave 1 (RED) the specs must fail
bundle exec rspec spec/path/of_this_wave_spec.rb

# Only before Waves 5 and 6: the full suite must be green
bundle exec rspec

# Wave 5: style. Wave 6: security
bundle exec rubocop
bundle exec brakeman
```

### Between Waves

```bash
# Ensure Wave 1 complete before Wave 2
git log --oneline -5  # Check commits

# Ensure database up to date
rails db:migrate:status

# Ensure dependencies installed
bundle list | grep [gem-name]
```

---

## Anti-Patterns

### Anti-Pattern 1: Premature Parallelization

**Problem:** Forcing parallelism on dependent tasks

```ruby
❌ WRONG:
Execute in parallel:
1. @migration_agent - CreateUsers
2. @model_agent - User model

Problem: Model tries to load before migration runs
```

**Solution:** Analyze dependencies first
```ruby
✅ CORRECT:
WAVE 1: @migration_agent - CreateUsers
WAVE 2: @model_agent - User model
```

### Anti-Pattern 2: False Independence

**Problem:** Assuming tasks are independent when they're not

```ruby
❌ WRONG:
Execute in parallel:
1. @service_agent - OrderService (calls ProductService.find_available)
2. @service_agent - ProductService

Problem: OrderService depends on ProductService
```

**Solution:** Check for cross-references
```ruby
✅ CORRECT:
WAVE 1: @service_agent - ProductService
WAVE 2: @service_agent - OrderService
```

### Anti-Pattern 3: Over-Sequencing

**Problem:** Running independent tasks sequentially

```ruby
❌ WRONG:
Step 1: Create User model
Step 2: Create Product model
Step 3: Create Category model

Problem: These are independent, wasting time
```

**Solution:** Group independent tasks
```ruby
✅ CORRECT:
Execute in parallel:
1. @model_agent - User
2. @model_agent - Product
3. @model_agent - Category
```

---

## Templates

### Template 1: Single Wave Prompt

```
Execute in parallel:

1. @[agent_name] - [Task 1]:
   - [Specification line 1]
   - [Specification line 2]
   - [Specification line 3]

2. @[agent_name] - [Task 2]:
   - [Specification line 1]
   - [Specification line 2]
   - [Specification line 3]

3. @[agent_name] - [Task 3]:
   - [Specification line 1]
   - [Specification line 2]
   - [Specification line 3]

All tasks are independent, execute simultaneously.

Verification:
[command to verify]

Time: [estimated time]
```

### Template 2: Multi-Wave Prompt

```
# [Feature Name] - Parallel Execution Plan

## Summary
- Sequential Time: [X hours]
- Parallel Time: [Y hours]
- Savings: [Z%]

## WAVE 1: [Layer Name] ([Time])

Execute in parallel:

1. @[agent] - [Task 1]
2. @[agent] - [Task 2]
3. @[agent] - [Task 3]

Verification: [commands]

---

## WAVE 2: [Layer Name] ([Time])

Execute in parallel (after WAVE 1):

1. @[agent] - [Task 1]
2. @[agent] - [Task 2]

Verification: [commands]

---

[Continue for all waves]

## Total Time
- Sequential: [X hours]
- Parallel: [Y hours]
- **Savings: [Z%]**
```

---

## Quick Reference

### When Can Tasks Run in Parallel?

✅ **YES - Parallel:**
- Different database tables (no foreign keys between them)
- Different models (no method calls between them)
- Different services (no cross-calls)
- Different controllers (different resources)
- Different views/components
- Different test files
- All QA tasks (security, quality, coverage)

❌ **NO - Sequential:**
- Migration → Migration (one agent creates them all)
- Migration → Model (model needs table)
- Parent Model → Child Model (if child has foreign key to parent)
- Service A → Service B (if B calls A)
- Failing specs → Implementation (RED before GREEN)
- Base Class → Subclass
- Concern → Model that includes it

### Time Savings by Pattern

| Pattern | Tasks | Sequential | Parallel | Savings |
|---------|-------|-----------|----------|---------|
| Model Layer | 3 models | 3h | 1h | 67% |
| Service Layer | 3 services | 6h | 2h | 67% |
| Controller Layer | 3 controllers | 4.5h | 1.5h | 67% |
| View Layer | 4 components | 4h | 1h | 75% |
| Test Layer | 4 specs | 3h | 45m | 75% |
| QA Review | 3 checks | 1.5h | 30m | 67% |

**Average Savings: 40-70%**

---

## Resources

- **Wave orchestration:** `/vep-wave` command (dispatches one wave in a single message)
- **Task format:** `planning/PHASE_PLAN.md` (XML tasks with `depends_on` and `<verification>`)
- **Dependency Analysis Tools:** Mermaid diagrams, dependency tables

---

**Remember:** The key to parallelism is identifying truly independent work. When in doubt, analyze dependencies carefully before executing in parallel.
