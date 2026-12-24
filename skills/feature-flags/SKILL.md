---
name: feature-flags
description: Feature flags in Rails using the Flipper gem — boolean flags, percentage rollouts, per-user/group enablement, and UI. Use when doing canary releases, A/B testing, or gating features behind a flag.
allowed-tools: Read, Write, Edit, Bash, Glob, Grep
---

# Feature Flags with Flipper

## Overview

Feature flags decouple deployment from release. Ship code dark, enable for a subset, then roll out progressively.

| Use Case | Flipper Feature |
|----------|----------------|
| Enable for all users | `Flipper.enable(:feature)` |
| Enable for one user | `Flipper.enable_actor(:feature, user)` |
| Enable for a group | `Flipper.enable_group(:feature, :admins)` |
| Percentage of users | `Flipper.enable_percentage_of_actors(:feature, 10)` |
| Percentage of time | `Flipper.enable_percentage_of_time(:feature, 5)` |
| Disable entirely | `Flipper.disable(:feature)` |

## Setup

```ruby
# Gemfile
gem "flipper"
gem "flipper-active_record"  # DB-backed storage (recommended)
gem "flipper-ui"             # Admin UI (optional)

# Or for simple apps:
# gem "flipper-active_record" pulls in flipper automatically
```

```bash
bin/rails generate flipper:active_record
bin/rails db:migrate
```

```ruby
# config/initializers/flipper.rb
require "flipper"
require "flipper/adapters/active_record"

Flipper.configure do |config|
  config.adapter { Flipper::Adapters::ActiveRecord.new }
end

# Register groups
Flipper.register(:admins) { |actor| actor.respond_to?(:admin?) && actor.admin? }
Flipper.register(:beta_users) { |actor| actor.respond_to?(:beta?) && actor.beta? }
```

### Admin UI (optional)

```ruby
# config/routes.rb
Rails.application.routes.draw do
  mount Flipper::UI.app(Flipper) => "/flipper",
        constraints: AdminConstraint.new  # protect with auth
end

# app/constraints/admin_constraint.rb
class AdminConstraint
  def matches?(request)
    # Same cookie as the authentication-flow skill. With Devise: request.env["warden"].user&.admin?
    Session.find_by(id: request.cookie_jar.signed[:session_id])&.user&.admin? || false
  end
end
```

## Checking Flags

### In controllers

```ruby
class BetaFeatureController < ApplicationController
  before_action :require_feature_flag

  def show
    # ...
  end

  private

  def require_feature_flag
    unless Flipper.enabled?(:new_dashboard, current_user)
      redirect_to root_path, alert: "Feature not available"
    end
  end
end
```

### In views

```erb
<% if Flipper.enabled?(:new_checkout, current_user) %>
  <%= render "checkout/new_flow" %>
<% else %>
  <%= render "checkout/legacy_flow" %>
<% end %>
```

### In service objects

Flag checks inside a service are fine — but side effects (mailers, jobs) stay in the controller:

```ruby
# ✅ Service only decides — no side effects
class Orders::CreateService < ApplicationService
  def call
    order = Order.new(order_attributes)
    order.save ? Success(order) : Failure(order.errors.full_messages.to_sentence)
  end
end

# ✅ Controller handles the flag + side effects after result
class OrdersController < ApplicationController
  def create
    result = Orders::CreateService.call(user: current_user, params: order_params)

    if result.success?
      if Flipper.enabled?(:instant_confirmation, current_user)
        ConfirmationMailer.instant(result.value!).deliver_later
      else
        ConfirmationMailer.standard(result.value!).deliver_later
      end
      redirect_to result.value!
    else
      render_service_failure(result.failure)
    end
  end
end
```

### Shorthand helper (optional concern)

```ruby
# app/controllers/concerns/feature_flaggable.rb
module FeatureFlaggable
  extend ActiveSupport::Concern

  included do
    helper_method :feature_enabled?
  end

  def feature_enabled?(flag)
    Flipper.enabled?(flag, current_user)
  end
end

# In view: <% if feature_enabled?(:new_dashboard) %>
```

## Managing Flags

### In console / seed / deployment

```ruby
# Enable globally
Flipper.enable(:dark_mode)

# Enable for a specific user
user = User.find(42)
Flipper.enable_actor(:dark_mode, user)

# Enable for admins group
Flipper.enable_group(:dark_mode, :admins)

# Canary: 5% of users
Flipper.enable_percentage_of_actors(:dark_mode, 5)

# Ramp up to 50%
Flipper.enable_percentage_of_actors(:dark_mode, 50)

# Full rollout
Flipper.enable(:dark_mode)

# Disable
Flipper.disable(:dark_mode)

# Check state
Flipper[:dark_mode].state        # :on / :off / :conditional
Flipper[:dark_mode].enabled?(user)
```

### Preloading flags to avoid N+1 in views

```ruby
# Nothing to add: Flipper's Rails engine preloads and memoizes every flag per request.
# config/application.rb, only to change the defaults:
config.flipper.preload = true   # or an array of flag names when there are hundreds
config.flipper.memoize = true
```

## Actor Requirements

Flipper requires actors to respond to `flipper_id`. Its Rails engine already adds it to every ActiveRecord model (`"User;42"`), so do not define it. Overriding it changes the id: users already enabled lose their flags and percentage rollouts pick other users. For actors that are not records, include `Flipper::Identifier`.

## Seeding Flags in Development

```ruby
# db/seeds.rb
# Ensure flags exist but don't override their state if already set
[
  :new_dashboard,
  :new_checkout,
  :dark_mode,
  :instant_confirmation
].each do |flag|
  Flipper.add(flag) unless Flipper.exist?(flag)
end

# Enable everything in development
if Rails.env.development?
  Flipper.enable(:new_dashboard)
  Flipper.enable(:new_checkout)
end
```

## Testing

```ruby
# spec/rails_helper.rb
# Nothing to configure: in the test env Flipper loads flipper/test_help, which uses a
# shared Memory adapter and resets all flags before each example.
# Do not call config.adapter here: a new Memory adapter per thread hides flags from system specs.
```

Flag behavior lives in the **controller**, not the service — test it with a request spec:

```ruby
RSpec.describe "Orders", type: :request do
  let(:user) { create(:user) }
  let(:valid_params) { { order: attributes_for(:order) } }

  before { sign_in user }

  context "when instant_confirmation flag is enabled" do
    before { Flipper.enable(:instant_confirmation) }

    it "sends instant confirmation email" do
      expect {
        post orders_path, params: valid_params
      }.to have_enqueued_mail(ConfirmationMailer, :instant)
    end
  end

  context "when instant_confirmation flag is disabled" do
    before { Flipper.disable(:instant_confirmation) }

    it "sends standard confirmation email" do
      expect {
        post orders_path, params: valid_params
      }.to have_enqueued_mail(ConfirmationMailer, :standard)
    end
  end
end
```

The service itself has no flag dependency — its spec tests only order creation:

```ruby
RSpec.describe Orders::CreateService do
  let(:user) { create(:user) }

  it "creates and returns the order" do
    result = described_class.call(user: user, params: attributes_for(:order))
    expect(result).to be_success
    expect(result.value!).to be_a(Order)
  end
end
```

## Checklist

- [ ] `flipper-active_record` in Gemfile + migration run
- [ ] Groups registered in initializer (`Flipper.register`)
- [ ] `flipper_id` not overridden on User (Flipper defines it)
- [ ] Admin UI mounted with auth constraint (never public)
- [ ] `config.flipper.preload` left on (default) to prevent N+1
- [ ] Flags seeded in `db/seeds.rb` for development
- [ ] Tests use `Flipper::Adapters::Memory` (not ActiveRecord)
- [ ] Flags disabled / cleaned up after full rollout (no dead flags)
