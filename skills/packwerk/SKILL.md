---
name: packwerk
description: Implements modular architecture with Packwerk for Rails applications. Use when creating packages, enforcing privacy boundaries, managing dependencies, preventing circular references, or when user mentions Packwerk, packages, modularization, or architectural boundaries.
allowed-tools: Read, Write, Edit, Bash, Glob, Grep
---

# Packwerk - Modular Architecture for Rails 8

## Overview

Packwerk is a gem by Shopify that helps enforce modular boundaries in Rails applications:
- Create explicit packages with clear boundaries
- Prevent privacy violations (accessing private constants)
- Prevent dependency violations (undeclared package dependencies)
- Detect and eliminate circular dependencies
- Gradually modularize existing monoliths
- Document architectural decisions

## Quick Start

```bash
# Add to Gemfile
bundle add packwerk packwerk-extensions   # Packwerk 3 moved the privacy checker to packwerk-extensions

# Initialize Packwerk configuration
bundle exec packwerk init

# Check for violations
bundle exec packwerk check

# Update package_todo.yml files
bundle exec packwerk update
```

## Project Structure

Packages live in `app/packs/` with a `_module` suffix. The Ruby namespace matches in PascalCase (e.g. `billing_module` → `BillingModule`). Services are nested under a sub-namespace (e.g. `BillingModule::Invoice::CreatorService`).

```
app/packs/
├── billing_module/
│   ├── package.yml
│   ├── app/
│   │   ├── models/
│   │   │   └── billing_module/
│   │   │       └── invoice/
│   │   │           └── invoice.rb        # BillingModule::Invoice::Invoice
│   │   ├── services/
│   │   │   └── billing_module/
│   │   │       └── invoice/
│   │   │           └── creator_service.rb  # BillingModule::Invoice::CreatorService
│   │   ├── repositories/
│   │   │   └── billing_module/
│   │   │       └── invoice/
│   │   │           └── invoice_repository.rb
│   │   ├── jobs/
│   │   │   └── billing_module/
│   │   │       └── invoice/
│   │   │           └── send_invoice_job.rb
│   │   └── public/
│   │       └── billing_module/
│   │           └── invoice/
│   │               └── creator.rb        # Public alias → CreatorService
│   └── spec/
│       └── billing_module/
├── orders_module/
│   ├── package.yml
│   ├── app/
│   │   ├── models/
│   │   │   └── orders_module/
│   │   │       └── order/
│   │   │           └── order.rb          # OrdersModule::Order::Order
│   │   └── services/
│   │       └── orders_module/
│   │           └── order/
│   │               └── processor_service.rb
│   └── spec/
└── users_module/
    ├── package.yml
    ├── app/
    │   └── models/
    │       └── users_module/
    │           └── user/
    │               └── user.rb           # UsersModule::User::User
    └── spec/

packwerk.yml                     # Packwerk configuration
package_todo.yml                 # Violation backlog (root)
app/packs/billing_module/package_todo.yml  # Package-specific backlog
```

## Configuration

### packwerk.yml

```yaml
# packwerk.yml
---
# Load the privacy checker (packwerk-extensions gem)
require:
  - packwerk/privacy/checker

# List of patterns for folders that contain packages ("." is the root package)
package_paths:
  - "."
  - app/packs/*

# List of patterns to exclude from parsing
exclude:
  - "{bin,node_modules,script,tmp,vendor}/**/*"
  - "**/*.rake"

# Acronyms: define them in config/initializers/inflections.rb. Packwerk reads the
# app's ActiveSupport inflections, not this file.
# Parallel processing for faster checks
parallel: true
```

## Package Configuration

### Basic Package

```yaml
# app/packs/billing_module/package.yml
---
enforce_dependencies: true   # Require explicit declarations
enforce_privacy: true        # Only app/public is visible to other packages

# List of packages this package depends on
dependencies:
  - '.'                             # Root package (ApplicationRecord, ApplicationService), not "self"
  - app/packs/users_module          # Can use UsersModule public API
  # Not orders_module: it already depends on billing_module, and cycles are invalid

# Free-form data for your own tooling. Packwerk ignores it
metadata:
  test_paths:
    - spec/
```

### Public vs Private Constants

```ruby
# app/packs/billing_module/app/models/billing_module/invoice/invoice.rb
# ❌ PRIVATE - Cannot be accessed from other packages (unless in public_path)
module BillingModule
  module Invoice
    class Invoice < ApplicationRecord
      # Private implementation
    end
  end
end

# app/packs/billing_module/app/public/billing_module/invoice/creator.rb
# ✅ PUBLIC - Pattern A: Simple alias (most common — Zeitwerk autoloads implementation)
module BillingModule
  module Invoice
    # Public API for creating invoices
    #
    # @example
    #   BillingModule::Invoice::Creator.call(order: order, user: user)
    #
    Creator = ::BillingModule::Invoice::CreatorService
  end
end

# app/packs/billing_module/app/public/billing_module/invoice/repository.rb
# ✅ PUBLIC - Pattern B: With require_relative (when autoload order matters)
require_relative "../../../repositories/billing_module/invoice/invoice_repository"

module BillingModule
  module Invoice
    # Public API for finding invoices
    #
    # @example
    #   BillingModule::Invoice::Repository.for_user(user)
    #
    Repository = ::BillingModule::Invoice::InvoiceRepository
  end
end
```

## Privacy Enforcement

### Privacy Violations

```ruby
# ❌ BAD - Privacy violation
# app/packs/orders_module/app/services/orders_module/order/processor_service.rb
module OrdersModule
  module Order
    class ProcessorService
      def process(order)
        # Direct access to private constant from billing_module package
        BillingModule::Invoice::Invoice.create!(order: order)  # ❌ Privacy violation!
      end
    end
  end
end
```

```ruby
# ✅ GOOD - Use public API
# app/packs/orders_module/app/services/orders_module/order/processor_service.rb
module OrdersModule
  module Order
    class ProcessorService
      def process(order)
        # Use public constant alias
        BillingModule::Invoice::Creator.call(order: order, user: order.user)  # ✅
      end
    end
  end
end
```

### Exposing Public APIs — Three Patterns

```ruby
# Pattern A: Simple alias (most common — Zeitwerk autoloads the implementation)
# app/packs/billing_module/app/public/billing_module/invoice/creator.rb
module BillingModule
  module Invoice
    # @example
    #   BillingModule::Invoice::Creator.call(order: order, user: user)
    Creator = ::BillingModule::Invoice::CreatorService
  end
end

# Pattern B: Alias with require_relative (when autoload order matters)
# app/packs/billing_module/app/public/billing_module/payment/processor.rb
require_relative "../../../services/billing_module/payment/processor_service"

module BillingModule
  module Payment
    # @example
    #   BillingModule::Payment::Processor.call(invoice_id: invoice.id)
    Processor = ::BillingModule::Payment::ProcessorService
  end
end

# Pattern C: Full module implementation (facade/adapter — use when API needs own logic)
# app/packs/billing_module/app/public/billing_module/payment/gateway.rb
module BillingModule
  module Payment
    module Gateway
      class << self
        # @example
        #   BillingModule::Payment::Gateway.instance(role: :admin)
        def instance(role: :standard)
          BillingModule::Payment::GatewayService.instance(role: role)
        end

        delegate :enabled?, to: :"BillingModule::Payment::GatewayService"
      end
    end
  end
end

# app/packs/billing_module/app/public/billing_module/invoice/types.rb
# ✅ Public API - Types and constants (no alias needed for plain constants)
module BillingModule
  module Invoice
    module Types
      DRAFT = "draft"
      PENDING = "pending"
      PAID = "paid"
      CANCELLED = "cancelled"

      ALL = [DRAFT, PENDING, PAID, CANCELLED].freeze
    end
  end
end
```

## Side Effects Philosophy

**⚠️ IMPORTANT - Package Services Must Be Pure:**

Services within packages should be **PURE** - they handle business logic and return results, but **NOT side effects**:
- ✅ Package services: Business logic, validation, data transformation, return results
- ❌ Package services: NO mailers, NO broadcasts, NO ApplicationEvent.dispatch
- ✅ Controllers: Handle side effects AFTER successful service execution

For multiple side effects (3+), use **Event Dispatcher pattern** in controller (see `@event_dispatcher_agent`).

```ruby
# ❌ DON'T: Side effects in package service
module BillingModule
  module Invoice
    class CreatorService < ApplicationService
      def call
        invoice = Invoice.create!(order_id: @order.id)
        ApplicationEvent.dispatch(:invoice_created, invoice)  # ❌ Side effect!
        Success(invoice)
      end
    end
  end
end

# ✅ DO: Pure service, controller handles side effects
module BillingModule
  module Invoice
    class CreatorService < ApplicationService
      def initialize(order:, user:)
        @order = order
        @user = user
      end

      def call
        invoice = Invoice.new(order_id: @order.id, user_id: @user.id, amount_cents: @order.total_cents)
        # ✅ Pure - just creates and returns
        invoice.save ? Success(invoice) : Failure(invoice.errors.full_messages.to_sentence)
      end
    end
  end
end

# Controller orchestrates side effects
class InvoicesController < ApplicationController
  def create
    authorize @order, :invoice?
    result = BillingModule::Invoice::Creator.call(order: @order, user: current_user)

    if result.success?
      # ✅ Controller handles side effects explicitly
      ApplicationEvent.dispatch(:invoice_created, result.value!)
      redirect_to billing_invoice_path(result.value!)
    else
      redirect_to @order, alert: result.failure
    end
  end
end
```

**Key Rules:**
- Package services return data, not trigger side effects
- Controllers orchestrate side effects after service success
- No callbacks with side effects (after_create, after_commit, etc.)
- This keeps packages testable, predictable, and loosely coupled

## Dependency Management

### Declaring Dependencies

```yaml
# app/packs/orders_module/package.yml
---
enforce_dependencies: true

# Explicit dependencies
dependencies:
  - '.'                              # Root package (ApplicationRecord, ApplicationService), not "self"
  - app/packs/users_module           # Can use UsersModule public API
  - app/packs/billing_module         # Can use BillingModule public API
  - app/packs/inventory_module       # Can use InventoryModule public API

metadata:
  test_paths:
    - spec/
```

### Dependency Violations

```ruby
# ❌ BAD - Undeclared dependency
# app/packs/orders_module/app/services/orders_module/order/processor_service.rb
module OrdersModule
  module Order
    class ProcessorService < ApplicationService
      def call
        # notifications_module is not in orders_module/package.yml
        NotificationsModule::Email::Sender.call(order: @order)  # ❌ Dependency violation!
      end
    end
  end
end
```

```yaml
# ✅ GOOD - Option 1: declare the dependency in the package.yml of the calling package
dependencies:
  - app/packs/notifications_module
```

```ruby
# Then use the public API from the controller (NOT a callback)
class OrdersController < ApplicationController
  def create
    authorize OrdersModule::Order::Order
    result = OrdersModule::Order::Creator.call(user: current_user, params: order_params)

    if result.success?
      NotificationsModule::Email::Sender.call(order: result.value!)  # ✅ Explicit in controller
      redirect_to orders_path
    else
      redirect_to new_order_path, alert: result.failure
    end
  end
end

# Option 2: dispatch an event instead of calling the package
#   ApplicationEvent.dispatch(:order_created, result.value!)

# app/packs/notifications_module/app/public/notifications_module/order_created_handler.rb
module NotificationsModule
  class OrderCreatedHandler
    def call(order)
      OrderMailer.created(order).deliver_later
    end
  end
end

# app/events/order_events.rb (root package) connects both. Event names are Symbols
ApplicationEvent.on(:order_created) { |order| NotificationsModule::OrderCreatedHandler.new.call(order) }
```

## Circular Dependencies

### Detecting Circular Dependencies

```bash
# Only `validate` detects cycles; `check` does not
bundle exec packwerk validate

# Example output:
# Expected the package dependency graph to be acyclic, but it contains the following circular dependencies:
#   - app/packs/orders_module → app/packs/billing_module → app/packs/orders_module
```

### Breaking Circular Dependencies

```ruby
# ❌ BAD - Circular dependency
# orders depends on billing
# billing depends on orders
# This creates a cycle!

# app/packs/orders_module/app/models/orders_module/order/order.rb
module OrdersModule
  module Order
    class Order < ApplicationRecord
      def create_invoice
        BillingModule::Invoice::Creator.call(order: self, user: user)  # orders → billing
      end
    end
  end
end

# app/packs/billing_module/app/models/billing_module/invoice/invoice.rb
module BillingModule
  module Invoice
    class Invoice < ApplicationRecord
      def recalculate
        OrdersModule::Order::Finder.call(order_id).total_cents  # billing → orders (cycle!)
      end
    end
  end
end
```

```ruby
# ✅ GOOD - Break cycle with events dispatched from controller
# Solution 1: Use Event Dispatcher from controller (preferred)

# app/controllers/orders_controller.rb (root package)
class OrdersController < ApplicationController
  def create
    authorize OrdersModule::Order::Order
    result = OrdersModule::Order::Creator.call(user: current_user, params: order_params)

    if result.success?
      # ✅ orders_module does not know that billing_module reacts
      ApplicationEvent.dispatch(:order_created, result.value!)
      redirect_to orders_path
    else
      redirect_to new_order_path, alert: result.failure
    end
  end
end

# app/packs/billing_module/app/public/billing_module/order_created_handler.rb
module BillingModule
  class OrderCreatedHandler
    def call(order)
      Invoice::CreatorService.call(order: order, user: order.user)
    end
  end
end

# app/events/order_events.rb (root package)
ApplicationEvent.on(:order_created) { |order| BillingModule::OrderCreatedHandler.new.call(order) }

# Solution 2: Extract shared package
# Create app/packs/contracts_module with shared interfaces. orders_module and
# billing_module both list it in their package.yml dependencies (no cycle)

# app/packs/contracts_module/app/public/contracts_module/invoice_data.rb
module ContractsModule
  InvoiceData = Data.define(:order_id, :amount_cents, :items)
end
```

## TDD Workflow with Packwerk

```
Packwerk Development Cycle:
- [ ] Step 1: Design package boundaries
- [ ] Step 2: Create package.yml
- [ ] Step 3: Define public API in public_path
- [ ] Step 4: Write tests for public API
- [ ] Step 5: Implement package logic (RED → GREEN)
- [ ] Step 6: Run packwerk check
- [ ] Step 7: Fix violations or update package_todo.yml
- [ ] Step 8: Refactor with confidence
```

## Working with package_todo.yml

### Understanding Violations

```yaml
# app/packs/orders_module/package_todo.yml
---
# This file contains a list of violations that need to be fixed
# Run `bundle exec packwerk update-todo` to regenerate this file

app/packs/billing_module:
  "::BillingModule::Invoice::Invoice":
    violations:
    - privacy
    files:
    - app/packs/orders_module/app/services/orders_module/order/processor_service.rb
  "::BillingModule::Payment::Processor":
    violations:
    - dependency
    files:
    - app/packs/orders_module/app/services/orders_module/order/payer_service.rb
```

### Fixing Violations

```ruby
# BEFORE - Privacy violation recorded in package_todo.yml
# app/packs/orders_module/app/services/orders_module/order/processor_service.rb
BillingModule::Invoice::Invoice.create!(order_id: order.id)  # ❌ Privacy violation

# AFTER - Use public API
BillingModule::Invoice::Creator.call(order: order, user: order.user)  # ✅ Fixed!

# Then regenerate package_todo.yml
# bundle exec packwerk update-todo
# Violation will be removed from package_todo.yml
```

## Migration Strategies

### Gradual Modularization

```ruby
# Step 1: Start with enforce_privacy: false, enforce_dependencies: false
# app/packs/billing_module/package.yml
---
enforce_privacy: false
enforce_dependencies: false

# Step 2: Create package structure
# Move files into package directories

# Step 3: Define public API
# Create app/packs/billing_module/app/public/billing_module/invoice/creator.rb

# Step 4: Enable privacy enforcement
enforce_privacy: true  # Uncomment to start catching privacy violations

# Step 5: Run packwerk check and fix violations
bundle exec packwerk check
bundle exec packwerk update  # Record remaining violations

# Step 6: Gradually fix violations in package_todo.yml

# Step 7: Enable dependency enforcement
enforce_dependencies: true

# Step 8: Declare dependencies explicitly in package.yml

# Step 9: Fix dependency violations
```

### Package Extraction

```ruby
# Extract a package from existing code
# Example: Extracting "billing" from monolithic app/models

# BEFORE - Monolithic structure
app/
├── models/
│   ├── invoice.rb
│   ├── payment.rb
│   └── subscription.rb
└── services/
    └── billing_service.rb

# AFTER - Package structure (note: app/packs/, _module suffix)
app/packs/
└── billing_module/
    ├── package.yml
    ├── app/
    │   ├── models/
    │   │   └── billing_module/
    │   │       └── invoice/
    │   │           └── invoice.rb        # BillingModule::Invoice::Invoice
    │   ├── services/
    │   │   └── billing_module/
    │   │       └── invoice/
    │   │           └── creator_service.rb # BillingModule::Invoice::CreatorService
    │   └── public/
    │       └── billing_module/
    │           └── invoice/
    │               └── creator.rb        # Public alias
    └── spec/
        └── billing_module/

# Move files and update namespaces
# OLD: class Invoice < ApplicationRecord
# NEW: module BillingModule; module Invoice; class Invoice < ApplicationRecord

# Run packwerk check
bundle exec packwerk check

# Fix violations by updating references
# OLD: Invoice.find(id)
# NEW: BillingModule::Invoice::Repository.find(id)
```

## Integration with Rails

### Autoloading with Zeitwerk

```ruby
# config/application.rb
module MyApp
  class Application < Rails::Application
    # Autoload app/packs/*/app/* (models, services, public...)
    config.paths.add "app/packs", glob: "*/app/{*,*/concerns}", eager_load: true

    # app/packs is under app/, so without this Rails also eager loads the pack specs
    Rails.autoloaders.main.ignore(Rails.root.glob("app/packs/*/spec"))
  end
end

# config/initializers/inflections.rb
ActiveSupport::Inflector.inflections(:en) do |inflect|
  inflect.acronym "API"
  inflect.acronym "JSON"
end
```

### Routes Organization

```ruby
# config/routes.rb
Rails.application.routes.draw do
  # Package-specific routes can be defined in package
  # and included here, or defined inline with namespace

  namespace :billing, module: "billing_module" do    # BillingModule::InvoicesController
    resources :invoices, only: [:index, :show]
    resources :payments, only: [:create]
  end

  namespace :orders, module: "orders_module" do
    resources :orders do
      member do
        post :confirm
        post :cancel
      end
    end
  end
end
```

### Testing Package Boundaries

```ruby
# spec/packwerk_spec.rb
require "rails_helper"
require "open3"

RSpec.describe "Packwerk" do
  it "has no violations outside package_todo.yml" do
    output, status = Open3.capture2e("bundle exec packwerk check")
    expect(status).to be_success, output
  end

  it "has valid packages and no circular dependencies" do
    output, status = Open3.capture2e("bundle exec packwerk validate")
    expect(status).to be_success, output
  end
end

# Package-specific tests
# spec/packs/billing_module_spec.rb
require "rails_helper"

RSpec.describe "BillingModule Package" do
  describe "Public API" do
    it "exposes Invoice::Creator" do
      expect(BillingModule::Invoice::Creator).to be_a(Class)
      expect(BillingModule::Invoice::Creator).to respond_to(:call)
    end

    it "exposes Invoice::Repository" do
      expect(BillingModule::Invoice::Repository).to be_a(Class)
      expect(BillingModule::Invoice::Repository).to respond_to(:find)
    end

    it "exposes Payment::Processor" do
      expect(BillingModule::Payment::Processor).to be_a(Class)
      expect(BillingModule::Payment::Processor).to respond_to(:call)
    end
  end

  # Packwerk enforces privacy statically, not at runtime: private constants are
  # still reachable in specs. spec/packwerk_spec.rb covers it, do not expect NameError.
end
```

## Common Patterns

### Service as Public API (Constant Alias — most common)

```ruby
# app/packs/billing_module/app/public/billing_module/invoice/creator.rb
# ✅ Public API — Pattern A: simple alias, Zeitwerk autoloads the implementation
module BillingModule
  module Invoice
    # @example
    #   BillingModule::Invoice::Creator.call(order: order, user: user)
    Creator = ::BillingModule::Invoice::CreatorService
  end
end

# app/packs/billing_module/app/services/billing_module/invoice/creator_service.rb
# ❌ PRIVATE - Not accessible from other packages directly
module BillingModule
  module Invoice
    class CreatorService < ApplicationService
      def initialize(order:, user:)
        @order = order
        @user = user
      end

      def call
        invoice = Invoice.new(
          order_id: order.id,
          user_id: user.id,
          amount_cents: order.total_cents
        )
        # ✅ Service is pure - returns a Result without side effects
        # Controller handles event dispatching
        invoice.save ? Success(invoice) : Failure(invoice.errors.full_messages.to_sentence)
      end

      private

      attr_reader :order, :user
    end
  end
end
```

### Repository Pattern for Data Access

```ruby
# app/packs/billing_module/app/public/billing_module/invoice/repository.rb
# ✅ Public API - repository exposed via constant alias
module BillingModule
  module Invoice
    # @example
    #   BillingModule::Invoice::Repository.find(invoice_id)
    #
    # @example
    #   BillingModule::Invoice::Repository.for_user(user)
    #
    Repository = ::BillingModule::Invoice::InvoiceRepository
  end
end

# app/packs/billing_module/app/repositories/billing_module/invoice/invoice_repository.rb
# ❌ PRIVATE - Not accessible from other packages
module BillingModule
  module Invoice
    class InvoiceRepository
      def self.find(id)
        Invoice.find(id)
      end

      def self.for_user(user)
        Invoice.where(user: user).order(created_at: :desc)
      end

      def self.pending
        Invoice.where(status: "pending")
      end
    end
  end
end
```

### Facade as Public API (Full Module Implementation)

Use when the public API needs its own logic — e.g. adapting method signatures or delegating to multiple internals.

```ruby
# app/packs/billing_module/app/public/billing_module/payment/gateway.rb
# ✅ Public API - Pattern C: full module implementation (not just an alias)
module BillingModule
  module Payment
    module Gateway
      class << self
        # @example
        #   BillingModule::Payment::Gateway.instance(role: :admin)
        def instance(role: :standard)
          BillingModule::Payment::GatewayService.instance(role: role)
        end

        delegate :enabled?, to: :"BillingModule::Payment::GatewayService"
      end
    end
  end
end
```

## CI/CD Integration

### GitHub Actions

```yaml
# .github/workflows/packwerk.yml
name: Packwerk

on:
  pull_request:
    branches: [main]
  push:
    branches: [main]

jobs:
  packwerk:
    runs-on: ubuntu-latest

    steps:
      - uses: actions/checkout@v4

      - name: Set up Ruby
        uses: ruby/setup-ruby@v1
        with:
          ruby-version: 3.3
          bundler-cache: true

      - name: Check Packwerk violations
        run: bundle exec packwerk check

      # `check` fails on violations missing from package_todo.yml and on stale entries.
      # To stop new entries for a package, set enforce_privacy / enforce_dependencies to "strict".
      - name: Validate package.yml files
        run: bundle exec packwerk validate
```

### Pre-commit Hook

```bash
# .git/hooks/pre-commit
#!/bin/bash

echo "Running Packwerk checks..."

bundle exec packwerk check

if [ $? -ne 0 ]; then
  echo "❌ Packwerk violations detected!"
  echo "Run 'bundle exec packwerk check' to see details"
  echo "Fix violations or run 'bundle exec packwerk update' to record them"
  exit 1
fi

echo "✅ No Packwerk violations"
```

## Debugging Violations

### Understanding Error Messages

```bash
# Privacy violation
app/packs/orders_module/app/services/orders_module/order/processor_service.rb:5:8
Privacy violation: '::BillingModule::Invoice::Invoice' is private to 'app/packs/billing_module' but referenced from 'app/packs/orders_module'.
Is there a public entrypoint in 'app/packs/billing_module/app/public/' that you can use instead?

# Dependency violation
app/packs/users_module/app/models/users_module/user/user.rb:3:16
Dependency violation: ::ApplicationRecord belongs to '.', but 'app/packs/users_module' does not specify a dependency on '.'.

# Circular dependency (packwerk validate)
Expected the package dependency graph to be acyclic, but it contains the following circular dependencies:
  - app/packs/billing_module → app/packs/orders_module → app/packs/billing_module
```

### Finding Violation Location

```bash
# Check references made from one package
bundle exec packwerk check --packages=app/packs/billing_module

# Check specific file
bundle exec packwerk check app/packs/billing_module/app/models/billing_module/invoice/invoice.rb
```

## Best Practices

### Package Design Principles

```yaml
# ✅ GOOD - Small, focused packages (note: app/packs/, _module suffix)
app/packs/
├── billing_module/          # Single responsibility → BillingModule
├── orders_module/           # Single responsibility → OrdersModule
├── inventory_module/        # Single responsibility → InventoryModule
└── notifications_module/    # Single responsibility → NotificationsModule

# ❌ BAD - Large, unfocused packages
app/packs/
├── core_module/             # Too broad
└── everything_else_module/  # Not modular
```

### Public API Design

```ruby
# ✅ GOOD - Minimal public API via constant aliases
# Each alias exposes one service/repo/query and lives in its own file
# (app/public/billing_module/invoice/creator.rb, .../canceller.rb), as Zeitwerk requires
module BillingModule
  module Invoice
    Creator   = ::BillingModule::Invoice::CreatorService    # one service
    Canceller = ::BillingModule::Invoice::CancellerService  # one service
    Repository = ::BillingModule::Invoice::InvoiceRepository # one repo
  end
  module Payment
    Processor = ::BillingModule::Payment::ProcessorService  # one service
  end
end

# ❌ BAD - Exposing too much via one god-object
module BillingModule
  class << self
    def create_invoice(...) end
    def update_invoice(...) end
    def delete_invoice(...) end
    def recalculate_invoice(...) end
    def send_invoice_email(...) end    # ❌ Side effect in public API
    def process_refund(...) end
    def generate_pdf(...) end
    # ... 20 more methods - hard to test and discover
  end
end
```

### Dependency Direction

```
✅ GOOD - Dependencies flow inward
┌─────────────┐
│   Web UI    │
└──────┬──────┘
       │ depends on
┌──────▼───────┐
│   Domain     │
└──────┬───────┘
       │ depends on
┌──────▼───────┐
│   Platform   │
└──────────────┘

❌ BAD - Circular dependencies
┌─────────────┐
│   Orders    │◄──┐
└──────┬──────┘   │
       │          │
       │ depends  │ depends
       │ on       │ on
┌──────▼──────┐   │
│   Billing   │───┘
└─────────────┘
```

## Checklist

- [ ] `packwerk.yml` configured with package_paths
- [ ] Each package has `package.yml` with metadata
- [ ] `enforce_privacy: true` for new packages
- [ ] `enforce_dependencies: true` for new packages
- [ ] Public API defined in `public_path`
- [ ] Dependencies explicitly declared
- [ ] No circular dependencies
- [ ] CI/CD checks Packwerk violations
- [ ] `package_todo.yml` files are shrinking, not growing
- [ ] Tests verify package boundaries
- [ ] Public API is documented
- [ ] Namespaces follow Zeitwerk conventions
