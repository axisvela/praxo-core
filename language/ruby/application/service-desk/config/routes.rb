Rails.application.routes.draw do
  get '/drafts', to: 'desk#index'
  post '/drafts', to: 'desk#create'
  post '/drafts/:id/review', to: 'desk#review'
end
