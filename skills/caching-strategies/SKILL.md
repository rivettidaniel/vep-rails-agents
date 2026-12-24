---
name: caching-strategies
description: Implements Rails caching patterns for performance optimization. Use when adding fragment caching, Russian doll caching, low-level caching, cache invalidation, or when user mentions caching, performance, cache keys, or memoization.
allowed-tools: Read, Write, Edit, Bash, Glob, Grep
---

# Caching Strategies for Rails 8

## Overview

Rails provides multiple caching layers:
- **Fragment caching**: Cache view partials
- **Russian doll caching**: Nested cache fragments
- **Low-level caching**: Cache arbitrary data
- **HTTP caching**: Browser and CDN caching
- **Query caching**: Automatic within requests

**⚠️ IMPORTANT - Cache Invalidation Philosophy:**

Many Rails apps invalidate caches in `after_commit` callbacks. **This project does not:**
- ❌ NO callbacks for cache invalidation - it's a side effect
- ✅ Invalidate caches explicitly from controllers after successful save
- Helper methods in models, called from controllers
- For multiple side effects (3+), use **Event Dispatcher pattern** (see `@event_dispatcher_agent`)

Choose based on complexity:
- **1-2 side effects**: Call explicitly from controller
- **3+ side effects**: Use ApplicationEvent.dispatch()

## Quick Start

```ruby
# config/environments/development.rb
config.action_controller.perform_caching = true
config.cache_store = :memory_store

# config/environments/production.rb
config.cache_store = :solid_cache_store  # Rails 8 default
# OR
config.cache_store = :redis_cache_store, { url: ENV["REDIS_URL"] }
```

Enable caching in development:
```bash
bin/rails dev:cache
```

## Cache Store Options

| Store | Use Case | Pros | Cons |
|-------|----------|------|------|
| `:memory_store` | Development | Fast, no setup | Not shared, limited size |
| `:solid_cache_store` | Production (Rails 8) | Database-backed, no Redis | Slightly slower |
| `:redis_cache_store` | Production | Fast, shared | Requires Redis |
| `:file_store` | Simple production | Persistent, no Redis | Slow, not shared |
| `:null_store` | Testing | No caching | N/A |

## Fragment Caching

### Basic Fragment Cache

```erb
<%# app/views/events/_event.html.erb %>
<% cache event do %>
  <article class="event-card">
    <h3><%= event.name %></h3>
    <p><%= event.description %></p>
    <time><%= l(event.event_date, format: :long) %></time>
    <%= render event.venue %>
  </article>
<% end %>
```

### Cache Key Components

Rails generates cache keys from:
- Model name
- Model ID
- `updated_at` timestamp
- Template digest (automatic)

```ruby
# Generated key example:
# views/events/show:abc123digest/events/123   (updated_at is stored as the entry's version, not in the key)
```

### Custom Cache Keys

```erb
<%# With version %>
<% cache [event, "v2"] do %>
  ...
<% end %>

<%# With user-specific content %>
<% cache [event, current_user] do %>
  ...
<% end %>

<%# With explicit key %>
<% cache "featured-events-#{Date.current}" do %>
  <%= render @featured_events %>
<% end %>
```

## Russian Doll Caching

Nested caches where inner caches are reused when outer cache is invalidated:

```erb
<%# app/views/events/show.html.erb %>
<% cache @event do %>
  <h1><%= @event.name %></h1>

  <section class="vendors">
    <% @event.vendors.each do |vendor| %>
      <% cache vendor do %>
        <%= render partial: "vendors/card", locals: { vendor: vendor } %>
      <% end %>
    <% end %>
  </section>

  <section class="comments">
    <% @event.comments.each do |comment| %>
      <% cache comment do %>
        <%= render comment %>
      <% end %>
    <% end %>
  </section>
<% end %>
```

### Touch for Cascade Invalidation

```ruby
# app/models/comment.rb
class Comment < ApplicationRecord
  belongs_to :event, touch: true  # Updates event.updated_at when comment changes
end

# app/models/event_vendor.rb
class EventVendor < ApplicationRecord
  belongs_to :event, touch: true
  belongs_to :vendor
end

# Editing a Vendor does not touch its events, so the outer cache stays stale.
# In VendorsController#update, after saving: @vendor.events.touch_all
```

## Collection Caching

### Efficient Collection Rendering

```erb
<%# Caches each item individually %>
<%= render partial: "events/event", collection: @events, cached: true %>

<%# Equivalent to: %>
<% @events.each do |event| %>
  <% cache event do %>
    <%= render event %>
  <% end %>
<% end %>
```

### With Custom Cache Key

```erb
<%= render partial: "events/event",
           collection: @events,
           cached: ->(event) { [event, current_user.admin?] } %>
```

## Low-Level Caching

### Basic Read/Write

```ruby
# Read with block (fetch)
Rails.cache.fetch("stats/#{Date.current}", expires_in: 1.hour) do
  # Expensive calculation
  {
    total_events: Event.count,
    total_revenue: Order.sum(:total_cents)
  }
end

# Just read (returns nil if missing)
stats = Rails.cache.read("stats/#{Date.current}")

# Just write
Rails.cache.write("stats/#{Date.current}", stats, expires_in: 1.hour)

# Delete
Rails.cache.delete("stats/#{Date.current}")
```

### In Service Objects

```ruby
# app/services/dashboard_stats_service.rb
class DashboardStatsService
  CACHE_KEY = "dashboard_stats"
  CACHE_TTL = 15.minutes

  def call(account:)
    Rails.cache.fetch(cache_key(account), expires_in: CACHE_TTL) do
      calculate_stats(account)
    end
  end

  def invalidate(account:)
    Rails.cache.delete(cache_key(account))
  end

  private

  def cache_key(account)
    "#{CACHE_KEY}/#{account.id}"
  end

  def calculate_stats(account)
    {
      events_count: account.events.count,
      upcoming_events: account.events.upcoming.count,
      total_revenue: calculate_revenue(account)
    }
  end
end
```

### In Query Objects

```ruby
# app/queries/dashboard_stats_query.rb
class DashboardStatsQuery
  def initialize(account:, use_cache: true)
    @account = account
    @use_cache = use_cache
  end

  def upcoming_events(limit: 5)
    return fetch_upcoming_events(limit) unless @use_cache

    Rails.cache.fetch(cache_key("upcoming", limit), expires_in: 5.minutes) do
      fetch_upcoming_events(limit)
    end
  end

  private

  def cache_key(type, *args)
    "dashboard/#{@account.id}/#{type}/#{args.join('-')}"
  end

  def fetch_upcoming_events(limit)
    @account.events.upcoming.limit(limit).to_a
  end
end
```

## Cache Invalidation

### Time-Based Expiration

```ruby
Rails.cache.fetch("key", expires_in: 1.hour) { ... }
```

### Key-Based Expiration

```ruby
# Cache key includes timestamp, auto-expires when model changes
cache_key = event.cache_key_with_version  # microseconds; updated_at.to_i misses updates in the same second
Rails.cache.fetch(cache_key) { ... }
```

### Manual Invalidation

#### ❌ Anti-Pattern: Callback-Based Invalidation

```ruby
# ❌ DON'T: Automatic callbacks (standard Rails pattern but violates this project's philosophy)
class Event < ApplicationRecord
  after_commit :invalidate_caches  # ❌ Side effect in callback

  private

  def invalidate_caches
    Rails.cache.delete("featured_events")
    Rails.cache.delete_matched("dashboard/#{account_id}/*")
  end
end
```

**Problems:**
- Cache invalidation is a side effect (not data normalization)
- Hard to test (need to stub cache in model specs)
- Hidden behavior (not visible in controller)
- Violates this project's convention

#### ✅ Correct Pattern: Explicit Invalidation from Controller

```ruby
# ✅ GOOD: Helper method in model (no callback)
class Event < ApplicationRecord
  # Helper method (called explicitly from controller)
  # Exact keys: delete_matched raises NotImplementedError on Solid Cache
  def invalidate_caches
    Rails.cache.delete("featured_events")
    Rails.cache.delete("dashboard_stats/#{account_id}")
    Rails.cache.delete("dashboard/#{account_id}/upcoming/5")
  end
end

# Controller handles cache invalidation explicitly
class EventsController < ApplicationController
  def update
    if @event.update(event_params)
      @event.invalidate_caches  # ✅ Explicit side effect
      redirect_to @event
    else
      render :edit, status: :unprocessable_entity
    end
  end
end
```

#### ✅ Alternative: Service, with Invalidation in the Controller

```ruby
# ✅ GOOD: Service only changes data
module Events
  class UpdateService < ApplicationService
    def initialize(event:, params:)
      @event  = event
      @params = params
    end

    def call
      event.update!(params)
      Success(event)
    rescue ActiveRecord::RecordInvalid => e
      Failure(e.record.errors.full_messages.join(", "))
    end

    private

    attr_reader :event, :params
  end
end

# Controller calls service, then invalidates
class EventsController < ApplicationController
  def update
    result = Events::UpdateService.call(event: @event, params: event_params)

    if result.success?
      result.value!.invalidate_caches  # ✅ Explicit side effect
      redirect_to result.value!
    else
      flash.now[:alert] = result.failure
      render :edit, status: :unprocessable_entity
    end
  end
end
```

#### ✅ Alternative: Event Dispatcher for Multiple Side Effects

```ruby
# When you have 3+ side effects (cache + broadcast + email + etc.)
class EventsController < ApplicationController
  def update
    if @event.update(event_params)
      # ✅ One line handles all side effects
      ApplicationEvent.dispatch(:event_updated, @event)
      redirect_to @event
    else
      render :edit, status: :unprocessable_entity
    end
  end
end

# app/events/event_events.rb
module EventEvents # Zeitwerk requires the constant that matches the file name
  ApplicationEvent.on(:event_updated) { |event| event.invalidate_caches }
  ApplicationEvent.on(:event_updated) { |event| event.broadcast_update }
  ApplicationEvent.on(:event_updated) { |event| EventMailer.updated(event).deliver_later }
end
```

### Pattern-Based Deletion

```ruby
# Delete all keys matching pattern (Redis; Solid Cache raises NotImplementedError)
Rails.cache.delete_matched("dashboard/*")

# For Solid Cache / Memory Store, use namespaced keys
Rails.cache.delete("dashboard/#{account_id}/stats")
Rails.cache.delete("dashboard/#{account_id}/events")
```

## HTTP Caching

### Conditional GET (ETag/Last-Modified)

```ruby
class EventsController < ApplicationController
  def show
    @event = Event.find(params[:id])

    # Returns 304 Not Modified if unchanged
    if stale?(@event)
      respond_to do |format|
        format.html
        format.json { render json: @event }
      end
    end
  end

  def index
    @events = current_account.events.recent

    # With custom ETag
    if stale?(etag: @events, last_modified: @events.maximum(:updated_at))
      render :index
    end
  end
end
```

### Cache-Control Headers

```ruby
class Api::EventsController < Api::BaseController
  def show
    @event = Event.find(params[:id])

    # Pick one: a second expires_in overwrites the first
    # Private caching (browser only), the default. Use it for anything behind authentication
    expires_in 15.minutes

    # Public caching (CDN can cache), only if everyone may see the response:
    # expires_in 1.hour, public: true

    render json: @event
  end
end
```

## Memoization

### Instance Variable Memoization

```ruby
class EventPresenter < ApplicationPresenter
  def vendor_count
    @vendor_count ||= vendors.count
  end

  def total_cost
    @total_cost ||= calculate_total_cost
  end

  private

  def calculate_total_cost
    event_vendors.sum(:amount_cents)
  end
end
```

### Request-Scoped Memoization

```ruby
class Current < ActiveSupport::CurrentAttributes
  attribute :account, :dashboard_stats

  def dashboard_stats
    super || self.dashboard_stats = DashboardStatsService.new.call(account: account)
  end
end
```

## Counter Caching

### Built-in Counter Cache

```ruby
# Migration
add_column :events, :vendors_count, :integer, default: 0, null: false
# Existing rows start at 0. Backfill in db/data/: Event.find_each { |e| Event.reset_counters(e.id, :vendors) }

# Model
class Vendor < ApplicationRecord
  belongs_to :event, counter_cache: true
end

# Usage (no query needed)
event.vendors_count
```

### Custom Counter Cache

```ruby
# ❌ DON'T: Side effect in callback (violates project convention)
class Event < ApplicationRecord
  after_commit :update_account_counters  # ❌ Side effect in callback!

  private

  def update_account_counters
    account.update_columns(
      events_count: account.events.count,
      active_events_count: account.events.active.count
    )
  end
end

# ✅ DO: Call explicitly from controller after successful save
class EventsController < ApplicationController
  def create
    @event = Event.new(event_params)
    authorize @event

    if @event.save
      update_account_event_counters(@event.account)  # ✅ Explicit
      redirect_to @event
    else
      render :new, status: :unprocessable_entity
    end
  end

  private

  def update_account_event_counters(account)
    account.update_columns(
      events_count: account.events.count,
      active_events_count: account.events.active.count
    )
  end
end
```

## Testing Caching

### Spec Configuration

```ruby
# spec/rails_helper.rb
RSpec.configure do |config|
  config.around(:each, :caching) do |example|
    # config/environments/test.rb uses :null_store, which never stores anything
    perform, store, rails_cache = ActionController::Base.perform_caching, ActionController::Base.cache_store, Rails.cache
    ActionController::Base.perform_caching = true
    ActionController::Base.cache_store = Rails.cache = ActiveSupport::Cache::MemoryStore.new
    example.run
  ensure
    ActionController::Base.perform_caching = perform
    ActionController::Base.cache_store = store
    Rails.cache = rails_cache
  end
end
```

### Testing Cached Views

```ruby
RSpec.describe "Events", :caching, type: :request do
  it "caches the event show page" do
    event = create(:event)

    # First request - cache miss
    get event_path(event)
    expect(response.body).to include(event.name)

    # Update event
    event.update!(name: "New Name")

    # Second request - should show new name (cache invalidated)
    get event_path(event)
    expect(response.body).to include("New Name")
  end
end
```

### Testing Cache Invalidation

```ruby
RSpec.describe DashboardStatsService, :caching do
  describe "#invalidate" do
    it "clears the cache" do
      account = create(:account)
      service = described_class.new

      # Prime cache
      service.call(account: account)
      expect(Rails.cache.exist?("dashboard_stats/#{account.id}")).to be true

      # Invalidate
      service.invalidate(account: account)

      # Verify cache miss
      expect(Rails.cache.exist?("dashboard_stats/#{account.id}")).to be false
    end
  end
end
```

## Performance Monitoring

### Cache Hit/Miss Logging

```ruby
# config/environments/production.rb
config.action_controller.enable_fragment_cache_logging = true
```

### Custom Instrumentation

```ruby
# Subscribe to cache events
ActiveSupport::Notifications.subscribe("cache_read.active_support") do |*args|
  event = ActiveSupport::Notifications::Event.new(*args)
  Rails.logger.info "Cache #{event.payload[:hit] ? 'HIT' : 'MISS'}: #{event.payload[:key]}"
end
```

## Checklist

- [ ] Cache store configured for environment
- [ ] Fragment caching on expensive partials
- [ ] `touch: true` on belongs_to for Russian doll
- [ ] Collection caching with `cached: true`
- [ ] Low-level caching for expensive queries
- [ ] Cache invalidation strategy defined
- [ ] Counter caches for counts
- [ ] HTTP caching headers for API
- [ ] Cache warming for cold starts (if needed)
- [ ] Monitoring for hit/miss rates
