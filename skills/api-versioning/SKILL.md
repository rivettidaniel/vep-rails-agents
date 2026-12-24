---
name: api-versioning
description: Implements RESTful API design with versioning and request specs. Use when building APIs, adding API endpoints, versioning APIs, or when user mentions REST, JSON API, or API design.
allowed-tools: Read, Write, Edit, Bash
---

# API Versioning for Rails

## Overview

Well-structured APIs need versioning for backwards compatibility and clear organization.

## Versioning Strategies

| Strategy | URL Example | Header Example |
|----------|-------------|----------------|
| URL Path | `/api/v1/users` | - |
| Query Param | `/api/users?version=1` | - |
| Header | `/api/users` | `Accept: application/vnd.api+json; version=1` |
| Accept Header | `/api/users` | `Accept: application/vnd.myapp.v1+json` |

**Recommended**: URL Path versioning (most common, easiest to understand)

## Quick Setup

### Routes

```ruby
# config/routes.rb
Rails.application.routes.draw do
  namespace :api do
    namespace :v1 do
      resources :users, only: [:index, :show, :create, :update, :destroy]
      resources :posts, only: [:index, :show, :create]
    end

    # v2 with changes
    namespace :v2 do
      resources :users, only: [:index, :show, :create, :update, :destroy]
    end
  end
end
```

### Directory Structure

```
app/controllers/
├── api/
│   ├── base_controller.rb      # Shared API logic
│   ├── v1/
│   │   ├── base_controller.rb  # V1 base
│   │   ├── users_controller.rb
│   │   └── posts_controller.rb
│   └── v2/
│       ├── base_controller.rb  # V2 base
│       └── users_controller.rb
```

### Base Controller

```ruby
# app/controllers/api/base_controller.rb
module Api
  # ActionController::API: no CSRF check, no browser login redirect
  class BaseController < ActionController::API
    include Pundit::Authorization

    before_action :authenticate_api_user!  # see "API Authentication" below
    after_action :verify_authorized

    # Handle common errors
    rescue_from Pundit::NotAuthorizedError, with: :forbidden
    rescue_from ActiveRecord::RecordNotFound, with: :not_found
    rescue_from ActiveRecord::RecordInvalid, with: :unprocessable_entity
    rescue_from ActionController::ParameterMissing, with: :bad_request

    private

    def pundit_user = current_api_user

    def forbidden
      render json: { error: "Forbidden" }, status: :forbidden
    end

    def not_found(exception)
      render json: { error: exception.message }, status: :not_found
    end

    def unprocessable_entity(exception)
      render json: { errors: exception.record.errors }, status: :unprocessable_entity
    end

    def bad_request(exception)
      render json: { error: exception.message }, status: :bad_request
    end
  end
end
```

### Version Base Controller

```ruby
# app/controllers/api/v1/base_controller.rb
module Api
  module V1
    class BaseController < Api::BaseController
      # V1-specific configuration
    end
  end
end
```

### Resource Controller

```ruby
# app/controllers/api/v1/users_controller.rb
module Api
  module V1
    class UsersController < BaseController
      before_action :set_user, only: [:show, :update, :destroy]

      def index
        authorize User
        @users = policy_scope(User).paginate(page: params[:page], per_page: 25)
        render json: {
          data: UserSerializer.render_as_hash(@users, view: :summary),
          meta: pagination_meta(@users)
        }
      end

      def show
        render json: { data: UserSerializer.render_as_hash(@user, view: :detail) }
      end

      def create
        authorize User
        @user = User.create!(user_params)
        render json: { data: UserSerializer.render_as_hash(@user, view: :detail) }, status: :created
      end

      def update
        @user.update!(user_params)
        render json: { data: UserSerializer.render_as_hash(@user, view: :detail) }
      end

      def destroy
        @user.destroy
        head :no_content
      end

      private

      def set_user
        @user = policy_scope(User).find(params[:id])  # 404 if this user may not see it
        authorize @user
      end

      def user_params
        params.require(:user).permit(:name, :email)
      end

      def pagination_meta(collection)
        {
          current_page: collection.current_page,
          total_pages: collection.total_pages,
          total_count: collection.total_entries
        }
      end
    end
  end
end
```

### Policy

```ruby
# app/policies/user_policy.rb
class UserPolicy < ApplicationPolicy
  def index?   = user.present?
  def show?    = user&.admin? || own_record?
  def create?  = user&.admin?
  def update?  = show?
  def destroy? = user&.admin?

  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user

      user.admin? ? scope.all : scope.where(id: user.id)
    end
  end

  private

  def own_record? = user.present? && record == user
end
```

## Response Format

### Standard JSON Response

```json
{
  "data": {
    "id": 1,
    "name": "John Doe",
    "email": "john@example.com",
    "created_at": "2024-01-15T10:30:00Z"
  }
}
```

### Collection Response

```json
{
  "data": [
    { "id": 1, "name": "John Doe", ... },
    { "id": 2, "name": "Jane Roe", ... }
  ],
  "meta": {
    "current_page": 1,
    "total_pages": 10,
    "total_count": 100
  }
}
```

### Error Response

```json
{
  "error": "Record not found",
  "code": "not_found"
}

{
  "errors": {
    "email": ["has already been taken"],
    "name": ["can't be blank"]
  }
}
```

## Testing APIs

### Request Spec Template

```ruby
# spec/requests/api/v1/users_spec.rb
require 'rails_helper'

RSpec.describe 'Api::V1::Users', type: :request do
  let!(:admin) { create(:user, :admin, api_token: SecureRandom.hex(32)) }
  let(:api_user) { admin }
  let(:headers) do
    { 'Accept' => 'application/json', 'Content-Type' => 'application/json',
      'Authorization' => "Bearer #{api_user.api_token}" }
  end

  describe 'GET /api/v1/users' do
    let!(:users) { create_list(:user, 3) }

    it 'rejects a request without a token' do
      get '/api/v1/users'

      expect(response).to have_http_status(:unauthorized)
    end

    it 'returns all users to an admin' do
      get '/api/v1/users', headers: headers

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].size).to eq(4) # 3 and the admin
    end

    it 'returns paginated results' do
      get '/api/v1/users', params: { page: 1 }, headers: headers

      expect(json_response['meta']).to include('current_page', 'total_pages')
    end
  end

  describe 'GET /api/v1/users/:id' do
    let(:user) { create(:user) }

    it 'returns the user' do
      get "/api/v1/users/#{user.id}", headers: headers

      expect(response).to have_http_status(:ok)
      expect(json_response['data']['id']).to eq(user.id)
    end

    context 'when a regular user asks for someone else' do
      let(:api_user) { create(:user, api_token: SecureRandom.hex(32)) }

      it 'returns 404' do
        get "/api/v1/users/#{user.id}", headers: headers

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'when user not found' do
      it 'returns 404' do
        get '/api/v1/users/999999', headers: headers

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'POST /api/v1/users' do
    let(:valid_params) { { user: { name: 'Test', email: 'test@example.com' } } }

    it 'creates a user' do
      expect {
        post '/api/v1/users', params: valid_params.to_json, headers: headers
      }.to change(User, :count).by(1)

      expect(response).to have_http_status(:created)
    end

    context 'with invalid params' do
      let(:invalid_params) { { user: { name: '', email: '' } } }

      it 'returns validation errors' do
        post '/api/v1/users', params: invalid_params.to_json, headers: headers

        expect(response).to have_http_status(:unprocessable_entity)
        expect(json_response['errors']).to be_present
      end
    end
  end

  # Helper method
  def json_response
    JSON.parse(response.body)
  end
end
```

## API Authentication

### Token-Based Auth

```ruby
# app/controllers/api/base_controller.rb — add these private methods to the base controller above
module Api
  class BaseController < ActionController::API
    private

    def authenticate_api_user!
      token = request.headers['Authorization']&.split(' ')&.last
      @current_api_user = User.find_by(api_token: token) if token.present?  # nil would match any user without a token

      render json: { error: 'Unauthorized' }, status: :unauthorized unless @current_api_user
    end

    def current_api_user
      @current_api_user
    end
  end
end
```

### JWT Authentication

```ruby
# Using jwt gem
def authenticate_api_user!
  token = request.headers['Authorization']&.split(' ')&.last
  return unauthorized unless token

  payload = JWT.decode(token, Rails.application.secret_key_base).first
  @current_api_user = User.find(payload['user_id'])
rescue JWT::DecodeError, ActiveRecord::RecordNotFound
  unauthorized
end

def unauthorized
  render json: { error: 'Unauthorized' }, status: :unauthorized
end
```

## Workflow Checklist

```
API Implementation:
- [ ] Define routes in namespace
- [ ] Create base controller with error handling
- [ ] Create version-specific base controller
- [ ] Create resource controller
- [ ] Add authentication, and `authorize` + `policy_scope` in every action
- [ ] Write request specs
- [ ] Document API endpoints
```
