class SavedSearchesController < ApplicationController
  before_action :set_saved_search, except: %i[ index create ]

  def index
    @saved_searches = current_user.saved_searches.order(:search_name, :id)
  end

  def show
    if (missing = @saved_search.missing_reference)
      redirect_to saved_searches_path, alert: "This search cannot be opened because its #{missing} is no longer available."
    elsif (account_id = @saved_search.criteria["account_id"])
      redirect_to account_transactions_path(account_id, @saved_search.search_params)
    else
      redirect_to transactions_path(@saved_search.search_params)
    end
  end

  def create
    @saved_search = current_user.saved_searches.build(search_name_params)
    @saved_search.criteria = SavedSearch.criteria_from(params)
    if @saved_search.save
      redirect_to saved_searches_path, notice: "Search saved.", status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if @saved_search.update(search_name_params)
      redirect_to saved_searches_path, notice: "Search renamed.", status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @saved_search.destroy!
    redirect_to saved_searches_path, notice: "Search deleted.", status: :see_other
  end

  private
    def set_saved_search
      @saved_search = current_user.saved_searches.find(params[:id])
    end

    def search_name_params
      params.expect(saved_search: [ :search_name ])
    end
end
