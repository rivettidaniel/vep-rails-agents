---
name: rails-service-object
description: Creates service objects following single-responsibility principle with comprehensive specs. Use when extracting business logic from controllers, creating complex operations, implementing interactors, or when user mentions service objects or POROs.
allowed-tools: Read, Write, Edit, Bash
---

# Rails Service Object Pattern

## Overview

Service objects encapsulate business logic:
- Single responsibility (one public method: `#call`)
- Easy to test in isolation
- Reusable across controllers, jobs, rake tasks
- Clear input/output contract
- Dependency injection for testability

## When to Use Service Objects

| Scenario | Use Service Object? |
|----------|---------------------|
| Complex business logic | Yes |
| Multiple model interactions | Yes |
| External API calls | Yes |
| Logic shared across controllers | Yes |
| Simple CRUD operations | No (use model) |
| Single model validation | No (use model) |

## Workflow Checklist

```
Service Object Progress:
- [ ] Step 1: Define input/output contract
- [ ] Step 2: Create service spec (RED)
- [ ] Step 3: Run spec (fails - no service)
- [ ] Step 4: Create service file with empty #call
- [ ] Step 5: Run spec (fails - wrong return)
- [ ] Step 6: Implement #call method
- [ ] Step 7: Run spec (GREEN)
- [ ] Step 8: Add error case specs
- [ ] Step 9: Implement error handling
- [ ] Step 10: Final spec run
```

## Step 1: Define Contract

```markdown
## Service: Orders::CreateService

### Purpose
Creates a new order with inventory validation and payment processing.

### Input
- user: User (required) - The user placing the order
- items: Array<Hash> (required) - Items to order [{product_id:, quantity:}]
- payment_method_id: Integer (optional) - Saved payment method

### Output (dry-monads Result)
Success:
- success?: true
- value!: Order instance

Failure:
- failure?: true
- failure: String (error message). If the charge fails, `{ message:, order_id: }`: the order stays pending

### Dependencies
- inventory_service: Checks product availability
- payment_gateway: Processes payment

### Side Effects
- Creates Order and OrderItem records
- Decrements inventory
- Charges payment method
- None beyond these: the controller sends the confirmation email after success
```

## Step 2: Service Spec

Location: `spec/services/orders/create_service_spec.rb`

```ruby
# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Orders::CreateService do
  let(:dependencies) { {} }
  let(:user) { create(:user) }
  let(:product) { create(:product, inventory_count: 10) }
  let(:items) { [{ product_id: product.id, quantity: 2 }] }

  describe '#call' do
    subject(:result) { described_class.call(user: user, items: items, **dependencies) }

    context 'with valid inputs' do
      it 'returns success' do
        expect(result).to be_success
      end

      it 'creates an order' do
        expect { result }.to change(Order, :count).by(1)
      end

      it 'returns the order' do
        expect(result.value!).to be_a(Order)
        expect(result.value!.user).to eq(user)
      end
    end

    context 'with empty items' do
      let(:items) { [] }

      it 'returns failure' do
        expect(result).to be_failure
      end

      it 'returns error message' do
        expect(result.failure).to eq('No items provided')
      end
    end

    context 'with insufficient inventory' do
      let(:items) { [{ product_id: product.id, quantity: 100 }] }

      it 'returns failure' do
        expect(result).to be_failure
      end

      it 'does not create order' do
        expect { result }.not_to change(Order, :count)
      end
    end

    context 'when the charge fails' do
      let(:gateway) { instance_double(PaymentGateway) }
      let(:dependencies) { { payment_method_id: 1, payment_gateway: gateway } }

      before { allow(gateway).to receive(:charge).and_raise(PaymentError, 'Card declined') }

      it 'keeps the order pending so the payment can be retried' do
        expect(result.failure).to eq(message: 'Card declined', order_id: Order.last.id)
        expect(Order.last).to be_pending
      end
    end
  end
end
```

## Step 3-6: Implement Service

Location: `app/services/orders/create_service.rb`

```ruby
# frozen_string_literal: true

module Orders
  class CreateService < ApplicationService
    def initialize(user:, items:, payment_method_id: nil,
                   inventory_service: InventoryService.new,
                   payment_gateway: PaymentGateway.new)
      @user = user
      @items = items
      @payment_method_id = payment_method_id
      @inventory_service = inventory_service
      @payment_gateway = payment_gateway
    end

    def call
      return Failure('No items provided') if items.empty?
      return Failure('Insufficient inventory') unless inventory_available?(items)

      order = create_order(user, items)
      return Success(order) unless payment_method_id

      # The order is already saved. If the charge fails it stays pending and PayService can be
      # called again for it: calling CreateService again would create a second order
      PayService.call(order: order, payment_method_id: payment_method_id, payment_gateway: payment_gateway)
    rescue ActiveRecord::RecordInvalid => e
      Failure(e.message)
    end

    private

    attr_reader :user, :items, :payment_method_id, :inventory_service, :payment_gateway

    def inventory_available?(items)
      items.all? do |item|
        inventory_service.available?(item[:product_id], item[:quantity])
      end
    end

    def create_order(user, items)
      ActiveRecord::Base.transaction do
        order = Order.create!(user: user, status: :pending)

        items.each do |item|
          order.order_items.create!(
            product_id: item[:product_id],
            quantity: item[:quantity]
          )
          inventory_service.decrement(item[:product_id], item[:quantity])
        end

        order
      end
    end
  end
end
```

Location: `app/services/orders/pay_service.rb` (first charge and retries)

```ruby
# frozen_string_literal: true

module Orders
  class PayService < ApplicationService
    def initialize(order:, payment_method_id:, payment_gateway: PaymentGateway.new)
      @order = order
      @payment_method_id = payment_method_id
      @payment_gateway = payment_gateway
    end

    def call
      return failure('Order is not pending') unless order.pending?

      payment_gateway.charge(
        amount: order.total,
        payment_method_id: payment_method_id,
        idempotency_key: "order-#{order.id}-#{payment_method_id}" # two clicks charge once
      )
      order.update!(status: :paid)
      Success(order)
    rescue PaymentError => e
      failure(e.message)
    end

    private

    attr_reader :order, :payment_method_id, :payment_gateway

    def failure(message) = Failure({ message: message, order_id: order.id })
  end
end
```

## dry-monads Result

Using **dry-monads** for Result objects:

**Installation:**

Add to `Gemfile`:
```ruby
gem 'dry-monads', '~> 1.6'
```

Then run: `bundle install`

**Usage:**

```ruby
# app/services/application_service.rb
class ApplicationService
  include Dry::Monads[:result]

  def self.call(...)
    new(...).call
  end
end
```

All services inherit from `ApplicationService` and use:
- `Success(data)` - Returns successful result
- `Failure(error)` - Returns failure result
- `.success?` - Check if successful
- `.failure?` - Check if failed
- `.value!` - Unwrap value (raises on Failure)
- `.value_or(default)` - Get value or default

## Calling Services

### From Controllers

```ruby
class OrdersController < ApplicationController
  def create
    authorize Order
    result = Orders::CreateService.call(
      user: current_user,
      items: order_params[:items],
      payment_method_id: order_params[:payment_method_id]
    )

    if result.success?
      render json: OrderSerializer.render(result.value!), status: :created
    else
      render json: { error: result.failure }, status: :unprocessable_entity
    end
  end
end
```

### Pattern Matching (Ruby 3+)

```ruby
def create
  authorize Order

  case Orders::CreateService.call(user: current_user, items: order_params[:items])
  in Dry::Monads::Success(order)
    render json: OrderSerializer.render(order), status: :created
  in Dry::Monads::Failure => failure  # Failure(error) does not match array failures like [:payment, msg]
    render json: { error: failure.failure }, status: :unprocessable_entity
  end
end
```

### From Jobs

```ruby
class ProcessOrderJob < ApplicationJob
  def perform(user_id, items)
    user = User.find(user_id)
    result = Orders::CreateService.call(user: user, items: items)

    unless result.success?
      Rails.logger.error("Order failed: #{result.failure}")
      # Handle failure (retry, notify, etc.)
    end
  end
end
```

## Testing with Mocked Dependencies

```ruby
RSpec.describe Orders::CreateService do
  let(:inventory_service) { instance_double(InventoryService) }
  let(:payment_gateway) { instance_double(PaymentGateway) }
  let(:service) { described_class.new(user: create(:user), items: [{ product_id: create(:product).id, quantity: 2 }], inventory_service: inventory_service, payment_gateway: payment_gateway) }

  before do
    allow(inventory_service).to receive(:available?).and_return(true)
    allow(inventory_service).to receive(:decrement)
    allow(payment_gateway).to receive(:charge)
  end

  # Tests...
end
```

## Directory Structure

```
app/services/
├── application_service.rb       # Base class with dry-monads
├── orders/
│   ├── create_service.rb
│   ├── cancel_service.rb
│   └── refund_service.rb
├── users/
│   ├── register_service.rb
│   └── update_profile_service.rb
└── payments/
    ├── charge_service.rb
    └── refund_service.rb
```

## Conventions

1. **Naming**: `Namespace::VerbService` (e.g., `Orders::CreateService`)
2. **Location**: `app/services/[namespace]/[name]_service.rb`
3. **Interface**: Single public method `#call`
4. **Return**: Always return `Success(data)` or `Failure(error)`
5. **Dependencies**: Inject via constructor
6. **Errors**: Catch and wrap in `Failure`, don't raise
7. **Monads**: Include `Dry::Monads[:result]` in ApplicationService

## Anti-Patterns to Avoid

1. **God service**: Too many responsibilities
2. **Hidden dependencies**: Using globals instead of injection
3. **No return contract**: Always return Success/Failure
4. **Raising exceptions**: Wrap in Failure instead
5. **Business logic in controller**: Extract to service
6. **Not using dry-monads**: Use Success/Failure consistently
