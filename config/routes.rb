Rails.application.routes.draw do
  resource :session, only: %i[ new create destroy ]
  resources :passwords, only: %i[ new create edit update ], param: :token
  resource :registration, only: %i[ new create ]

  # Passkeys: JSON endpoints driven by the passkey Stimulus controller.
  post "session/passkey/options", to: "sessions/passkeys#options", as: :passkey_session_options
  post "session/passkey", to: "sessions/passkeys#create", as: :passkey_session
  resources :passkeys, only: %i[ create edit update destroy ] do
    post :options, on: :collection
  end
  resource :reauthentication, only: %i[ new create ]
  resource :settings, only: %i[ show ]
  resource :dashboard, only: %i[ show ]

  resources :accounts do
    collection do
      post :combine
      delete :cleanup_empty
    end
    resources :transactions, only: %i[ index ]
    resources :csv_imports, controller: "csv/imports", except: %i[ edit ] do
      member do
        get :confirm
        post :parse
      end
    end
  end
  resources :import_rules, except: %i[ show ] do
    collection do
      get :preview_apply
      post :apply
    end
    member do
      get :preview
    end
  end
  resources :categories
  resources :currencies, only: %i[ index show ]
  resources :saved_searches, except: :new
  resources :transactions do
    member do
      post :unmerge
      post :exclude
      post :unexclude
    end
    collection do
      post :merge
      post :deduplicate
      delete :bulk_destroy
      post :bulk_exclude
      post :bulk_unexclude
    end
  end

  # Unified integrations page
  resource :integrations, only: [ :show ]

  # SimpleFIN integration routes
  namespace :simplefin do
    resources :accounts, only: [] do
      member do
        post :link
        delete :unlink
      end
    end
    resource :connection, only: %i[ new create destroy ] do
      member do
        post :refresh
      end
    end
  end

  # Lunch Flow integration routes
  namespace :lunchflow do
    resources :accounts, only: [] do
      member do
        post :link
        delete :unlink
      end
    end
    resource :connection, only: %i[ new create destroy ] do
      member do
        post :refresh
      end
    end
  end

  # Self-custody wallets tracked from public chain data (many per user)
  namespace :blockchain do
    resources :accounts, only: [] do
      member do
        post :link
        delete :unlink
      end
    end
    resources :connections, only: %i[ new create edit update destroy ] do
      member do
        post :refresh
      end
    end
  end

  # User-wide index of CSV imports (per-account routes nested under accounts above)
  namespace :csv do
    resources :imports, only: %i[ index ]
  end

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Serve coverage reports in development
  if Rails.env.development?
    get "/coverage", to: redirect("/coverage/index.html")
    mount Rack::Directory.new(Rails.root.join("coverage").to_s), at: "/coverage"
  end

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  root "home#index"
end
