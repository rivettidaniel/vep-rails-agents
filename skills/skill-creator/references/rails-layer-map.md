# Rails Layer Map — Existing Skills

Use this to avoid creating skills that duplicate existing coverage.

## Data Layer

| Skill | What it covers |
|-------|---------------|
| `rails-model-generator` | Model creation, validations, associations, scopes |
| `database-migrations` | Safe migrations, zero-downtime, indexes |
| `rails-concern` | Shared model behavior via modules |
| `rails-query-object` | Complex queries, N+1 prevention, filtering |
| `active-storage-setup` | File uploads, attachments, variants |
| `data-migrations` | Backfills separate from schema migrations |
| `bulk-operations` | insert_all, upsert_all, batches, imports |
| `database-locking` | Row locks, SKIP LOCKED, advisory locks |
| `soft-delete-patterns` | Discard gem, kept/discarded scopes |
| `search-patterns` | pg_search, ransack, searchkick |
| `multi-tenancy` | account_id scoping, tenant isolation |
| `read-model-patterns` | Materialized views, replicas, projections |

## Business Logic Layer

| Skill | What it covers |
|-------|---------------|
| `rails-service-object` | Service objects, dry-monads Result pattern |
| `form-object-patterns` | Multi-model forms, wizards |
| `rails-presenter` | View logic separation, decorators |
| `event-dispatcher-pattern` | 3+ side effects, ApplicationEvent bus |
| `service-composition-patterns` | Leaf vs orchestrator services, failure propagation |
| `error-handling-patterns` | Exception hierarchy, rescue_from, Failure to HTTP |
| `external-api-integration` | API gateways, response normalization, token refresh |
| `money-currency-patterns` | Integer cents, BigDecimal, formatting |
| `memoization-patterns` | In-process and request-scoped memoization |
| `feature-flags` | Flipper flags and rollouts |

## Authorization & Security

| Skill | What it covers |
|-------|---------------|
| `authorization-pundit` | Pundit policies, scopes, permitted attributes |

## Design Patterns

| Skill | What it covers |
|-------|---------------|
| `builder-pattern` | Complex multi-step object construction |
| `strategy-pattern` | Interchangeable algorithms (payment providers, exporters) |
| `template-method-pattern` | Workflows with customizable steps (importers) |
| `state-pattern` | State machines with transitions (order status) |
| `chain-of-responsibility-pattern` | Request processing pipelines |
| `factory-method-pattern` | Polymorphic object creation |
| `command-pattern` | Operations with undo/redo, queues |

## Controller & HTTP Layer

| Skill | What it covers |
|-------|---------------|
| `rails-controller` | RESTful controllers, strong params, thin actions |
| `api-serialization` | Blueprinter JSON output |
| `pagination-patterns` | will_paginate in HTML and APIs |
| `webhooks-receiving` | Signature verification, async and idempotent processing |

## Frontend Layer

| Skill | What it covers |
|-------|---------------|
| `hotwire-patterns` | Turbo Frames, Turbo Streams, Stimulus |
| `viewcomponent-patterns` | Reusable UI components |

## Background & Async

| Skill | What it covers |
|-------|---------------|
| `solid-queue-setup` | Background jobs, SolidQueue configuration |
| `job-fan-out-pattern` | Scheduler + worker split, perform_all_later, Set-based filtering |
| `queue-concurrency-throttling` | Per-queue thread cap for external API rate/burst limits |
| `action-mailer-patterns` | Transactional emails, previews, testing |
| `action-cable-patterns` | WebSocket real-time features |
| `outbox-pattern` | Atomic DB write + event publish, relay job |
| `idempotency-keys` | Safe retries for payments, webhooks, consumers |
| `kafka-karafka` | Kafka producers and consumers |
| `event-sourcing-rails` | RailsEventStore, AggregateRoot |

## Infrastructure

| Skill | What it covers |
|-------|---------------|
| `rails-architecture` | Layered architecture, structural decisions |
| `performance-optimization` | N+1 prevention, caching, eager loading |
| `caching-strategies` | Fragment, Russian doll, low-level, HTTP caching |
| `api-versioning` | Versioned REST APIs |
| `i18n-patterns` | Internationalization, localization |
| `authentication-flow` | Rails 8 built-in auth |
| `packwerk` | Package boundaries, enforcing privacy |

## Testing

| Skill | What it covers |
|-------|---------------|
| `tdd-cycle` | Red-Green-Refactor workflow |
| `playwright-system-testing` | E2E specs with Playwright |

## Meta / Tooling

| Skill | What it covers |
|-------|---------------|
| `skill-auditor` | Auditing and improving existing skill files |
| `skill-creator` | Creating new skills (this skill) |
| `parallel-execution-patterns` | Dependency analysis, waves of parallel agents |

---

## Gap detection

Before creating a new skill, ask: which row above does this fit under? If it fits under an existing skill, consider extending that skill instead. Create a new skill when:

- The domain is distinct enough to warrant its own file (different Rails layer, different pattern)
- The existing skill is already near 500 lines
- The new skill has a different "when to use" trigger from existing ones
