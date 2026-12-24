---
name: idempotency-keys
description: Idempotency key pattern - deduplicate requests via DB-persisted keys and Redis locks so payments, webhooks, and Kafka consumers are safe to retry. Use when an operation must execute exactly once regardless of retries.
allowed-tools: Read, Write, Edit, Bash
---

# Idempotency Keys Pattern

## Overview

Idempotency makes an operation safe to execute multiple times with the same result. It's essential for:

- **Payment processing** — network timeout retried by client should not double-charge
- **Webhook handlers** — Stripe, GitHub, and other services retry on timeout
- **Kafka consumers** — at-least-once delivery means the same message may arrive twice
- **Background job retries** — `retry_on` reruns the job on failure

**Three-layer defense:**

```
Layer 1: Redis lock          → Prevent concurrent execution of same key
             │
             ▼
Layer 2: DB lookup           → Return cached result if already processed
             │
             ▼
Layer 3: DB unique constraint → One caller claims the key, even if the Redis lock expired
```

## When to Use

| Scenario | Use Idempotency Keys? |
|----------|-----------------------|
| Payment charge endpoint | Yes — critical |
| Webhook handler (Stripe, GitHub) | Yes |
| Kafka consumer (at-least-once) | Yes |
| Background job with retry_on | No — guard with early return (`return if already_done?`) |
| Read (GET) requests | No — reads are inherently idempotent |
| Simple create with unique DB constraint | Maybe — DB constraint alone may suffice |

## Workflow Checklist

```
Idempotency Implementation Progress:
- [ ] Step 1: Create idempotency_records migration
- [ ] Step 2: Create IdempotencyRecord model
- [ ] Step 3: Create Idempotent::ExecuteService
- [ ] Step 4: Add RedisLock utility
- [ ] Step 5: Add middleware to extract Idempotency-Key header (for API endpoints)
- [ ] Step 6: Wrap target service call with Idempotent::ExecuteService
- [ ] Step 7: Schedule cleanup job (IdempotencyRecordsCleanupJob)
- [ ] Step 8: Write specs — first call, duplicate, concurrent, expiry
```

## Step 1: Migration

```ruby
# db/migrate/20240101000001_create_idempotency_records.rb
class CreateIdempotencyRecords < ActiveRecord::Migration[8.1]
  def change
    create_table :idempotency_records do |t|
      t.string   :idempotency_key, null: false
      t.string   :status,          null: false, default: "locked"
      t.text     :cached_result
      t.datetime :completed_at
      t.datetime :expires_at,      null: false
      t.string   :requester_type   # optional: "Payment", "Webhook", etc.
      t.timestamps
    end

    add_index :idempotency_records, :idempotency_key, unique: true
    add_index :idempotency_records, :expires_at
  end
end
```

## Step 2: IdempotencyRecord Model

```ruby
# app/models/idempotency_record.rb
class IdempotencyRecord < ApplicationRecord
  # Longer than the slowest operation: after this, a lock left by a dead process can be taken over
  STALE_AFTER = 10.minutes

  enum :status, {
    locked:    "locked",
    completed: "completed"
  }

  validates :idempotency_key, presence: true  # uniqueness comes from the DB index, see claim
  validates :expires_at, presence: true

  scope :expired, -> { where("expires_at < ?", Time.current) }

  # Returns the record to the one caller that may run the operation, nil to everyone else
  def self.claim(key, ttl:, requester_type: nil)
    create!(
      idempotency_key: key,
      status:          :locked,
      expires_at:      ttl.from_now,
      requester_type:  requester_type
    )
  rescue ActiveRecord::RecordNotUnique
    # The UPDATE is atomic, so only one caller can take over a stale lock
    taken = locked.where(idempotency_key: key, updated_at: ..STALE_AFTER.ago)
                  .update_all(updated_at: Time.current)
    find_by!(idempotency_key: key) if taken == 1
  end
end
```

## Step 3: Idempotent::ExecuteService

```ruby
# app/services/idempotent/execute_service.rb
module Idempotent
  class ExecuteService < ApplicationService
    DEFAULT_TTL      = 24.hours
    DEFAULT_LOCK_TTL = 30.seconds
    TRANSIENT        = %i[external_service rate_limited timeout].freeze  # Failure([code, message])

    # ApplicationService.call forwards the block to `new`; this service needs it in `call`
    def self.call(**options, &block) = new(**options).call(&block)

    def initialize(key:, ttl: DEFAULT_TTL, lock_ttl: DEFAULT_LOCK_TTL, requester_type: nil)
      @key            = key
      @ttl            = ttl
      @lock_ttl       = lock_ttl
      @requester_type = requester_type
    end

    def call(&block)
      # Fast path — already processed
      existing = IdempotencyRecord.find_by(idempotency_key: key)
      return deserialize(existing.cached_result) if existing&.completed?

      # Slow path — the Redis lock can expire, so the DB record decides who runs the operation
      with_redis_lock do
        record = IdempotencyRecord.claim(key, ttl: ttl, requester_type: requester_type)
        record ? execute_and_cache(record, &block) : cached_or_in_progress
      end
    rescue RedisLock::LockError
      in_progress
    rescue StandardError => e
      Rails.logger.error("Idempotent::ExecuteService error [#{key}]: #{e.message}")
      Failure(e.message)
    end

    private

    attr_reader :key, :ttl, :lock_ttl, :requester_type

    def cached_or_in_progress
      record = IdempotencyRecord.find_by(idempotency_key: key)
      record&.completed? ? deserialize(record.cached_result) : in_progress
    end

    def in_progress = Failure("Request already in progress — retry in #{lock_ttl.to_i} seconds")

    # If the block raises, the outcome is unknown: the record stays locked until STALE_AFTER
    def execute_and_cache(record)
      result = yield
      if transient?(result)
        record.destroy!  # not cached: the client can retry with the same key
        return result
      end

      record.update!(
        status:        :completed,
        cached_result: serialize(result),
        completed_at:  Time.current
      )
      result
    end

    def transient?(result)
      result.failure? && TRANSIENT.include?(Array(result.failure).first)
    end

    def with_redis_lock(&block)
      RedisLock.acquire("idempotency:#{key}", ttl: lock_ttl, &block)
    end

    def serialize(result)
      {
        success: result.success?,
        value:   result.success? ? result.value! : result.failure
      }.to_json
    end

    def deserialize(json)
      data = JSON.parse(json, symbolize_names: true)
      data[:success] ? Success(data[:value]) : Failure(data[:value])
    end
  end
end
```

Temporary failures (`Failure([:external_service, ...])`, `:rate_limited`, `:timeout`) are not cached. A timeout may still have charged the card, so pass the same key to the payment gateway as its own idempotency key.

## Step 4: RedisLock Utility

```ruby
# app/services/redis_lock.rb
class RedisLock
  class LockError < StandardError; end

  def self.acquire(key, ttl: 30.seconds, &block)
    redis = Redis.new(url: ENV.fetch("REDIS_URL"))
    lock_key = "lock:#{key}"

    token    = SecureRandom.hex(16)
    acquired = redis.set(lock_key, token, nx: true, ex: ttl.to_i)
    raise LockError, "Could not acquire lock for #{key}" unless acquired

    begin
      block.call
    ensure
      # Release only our own lock: it may have expired and belong to another process now
      redis.eval(
        "if redis.call('get', KEYS[1]) == ARGV[1] then return redis.call('del', KEYS[1]) else return 0 end",
        keys: [lock_key], argv: [token]
      )
    end
  end
end

RedisLockError = RedisLock::LockError
```

## Step 5: API Middleware (for REST endpoints)

```ruby
# app/middleware/idempotency_key_middleware.rb
class IdempotencyKeyMiddleware
  HEADER = "HTTP_IDEMPOTENCY_KEY"

  def initialize(app)
    @app = app
  end

  def call(env)
    env["idempotency_key"] = env[HEADER].presence
    @app.call(env)
  end
end

# config/application.rb — app/ is not autoloadable yet at this point
require_relative "../app/middleware/idempotency_key_middleware"
config.middleware.use IdempotencyKeyMiddleware
```

```ruby
# app/controllers/application_controller.rb
def idempotency_key
  request.env["idempotency_key"]
end
```

## Step 6: Usage in Controller or Consumer

**API endpoint (client sends Idempotency-Key header):**

```ruby
# app/controllers/payments_controller.rb
def create
  authorize Payment

  key = "#{current_user.id}:#{idempotency_key || SecureRandom.uuid}"  # scoped: never serve another user's cached result

  result = Idempotent::ExecuteService.call(
    key:            key,
    ttl:            24.hours,
    requester_type: "Payment"
  ) { Payments::ChargeService.call(user: current_user, params: payment_params) }

  if result.success?
    render json: result.value!, status: :created
  else
    render json: { error: result.failure }, status: :unprocessable_entity
  end
end
```

**Kafka consumer (message arrives more than once):**

```ruby
# app/consumers/payments_consumer.rb
class PaymentsConsumer < ApplicationConsumer
  def consume
    messages.each do |message|
      event_id = message.payload["event_id"]

      result = Idempotent::ExecuteService.call(
        key:            event_id,
        ttl:            48.hours,
        requester_type: "KafkaPayment"
      ) { Payments::ProcessService.call(payload: message.payload) }

      raise "Payment processing failed: #{result.failure}" if result.failure?  # logging alone would skip the DLQ
    end
  end
end
```

## Step 7: Cleanup Job

```ruby
# app/jobs/idempotency_records_cleanup_job.rb
class IdempotencyRecordsCleanupJob < ApplicationJob
  queue_as :maintenance

  def perform
    deleted = IdempotencyRecord.expired.delete_all
    Rails.logger.info("Idempotency cleanup: #{deleted} expired records removed")
  end
end
```

```yaml
# config/recurring.yml
production:
  idempotency_cleanup:
    class: IdempotencyRecordsCleanupJob
    schedule: every day at midnight
    queue: maintenance
```

## Testing

```ruby
RSpec.describe Idempotent::ExecuteService do
  include Dry::Monads[:result]

  let(:key) { SecureRandom.uuid }

  def call_service(&block)
    described_class.call(key: key, ttl: 1.hour, &block)
  end

  it "executes the block on first call and returns Success" do
    result = call_service { Success("payment_id_123") }
    expect(result).to be_success
    expect(result.value!).to eq("payment_id_123")
  end

  it "does not re-execute on duplicate call — returns cached result" do
    counter = 0
    2.times { call_service { counter += 1; Success("done") } }
    expect(counter).to eq(1)
  end

  it "returns the same result on duplicate call" do
    call_service { Success("first_result") }
    result = call_service { Success("this_should_not_run") }
    expect(result.value!).to eq("first_result")
  end

  it "caches definitive failures — does not re-execute them" do
    counter = 0
    2.times { call_service { counter += 1; Failure("invalid card") } }
    expect(counter).to eq(1)
  end

  it "does not cache temporary failures, so a retry runs again" do
    call_service { Failure([:external_service, "Gateway timeout"]) }
    expect(call_service { Success("paid") }).to be_success
  end

  it "answers 'in progress' while another request holds the key" do
    IdempotencyRecord.claim(key, ttl: 1.hour)
    expect { |block| expect(call_service(&block)).to be_failure }.not_to yield_control
  end

  it "takes over a lock left behind by a dead process" do
    IdempotencyRecord.claim(key, ttl: 1.hour).update!(updated_at: 1.hour.ago)
    expect(call_service { Success("done") }).to be_success
  end

  it "persists an IdempotencyRecord on first call" do
    expect { call_service { Success("ok") } }
      .to change(IdempotencyRecord, :count).by(1)
  end

  it "does not create a second record on duplicate call" do
    call_service { Success("ok") }
    expect { call_service { Success("ok") } }
      .not_to change(IdempotencyRecord, :count)
  end
end
```

## Anti-Patterns to Avoid

1. **Idempotency without TTL** — records accumulate forever; always set `expires_at`
2. **Storing sensitive data in `cached_result`** — tokens, passwords, full card numbers must never be cached
3. **Skipping Redis lock** — two concurrent requests with same key will both execute before either writes the DB record
4. **Using job's `retry_on` as idempotency** — jobs need early-return guards, not this pattern
5. **Raising inside the idempotent block** — return `Failure()`: a code in `TRANSIENT` allows a retry, any other is cached. An exception blocks the key until `STALE_AFTER`
6. **Idempotency key from untrusted input without validation** — validate UUID format to prevent cache poisoning
