# frozen_string_literal: true

# public institutions controller
class InstitutionsController < ApplicationController
  skip_before_action :verify_authenticity_token
  before_action :authenticate_user!, except: [:index]
  before_action :load_institution
  before_action :load_collections
  before_action :load_institutions
  before_action :filter_requests, only: [:index]
  layout 'application_v2'

  include HomeSearch

  def index
    assign_home_page_listing
    @themes = Theme.order(name: :asc)
    @sort_list = SortList.list
    @form_url = institution_path(path: params[:path])
    @disabled = true

    load_institution_footer

    respond_to do |format|
      format.html
      format.js
    end
  end

  private

  def load_institution
    @institution = Institution.friendly.find(params_list[:institution_id])
    @build_params = build_params.to_h
  end

  def load_institutions
    @institutions = [@institution]
    @build_params[:institution] = @institution.slug
  end

  def load_collections
    collection = Collection.published.order(title: :asc)
    if params_list[:collection_id]
      load_requested_collection(collection)
    else
      @collection = collection
                    .joins(:institution)
                    .where('institutions.slug in (?)', params_list[:institution_id])
    end
  end

  # An unknown or unpublished uid used to reach `nil.title` and answer 500. A
  # collection that cannot be found is a 404, which `exception_handler` renders from
  # RecordNotFound, the way an unknown institution slug already is.
  def load_requested_collection(collection)
    requested = collection.find_by(uid: params_list[:collection_id])
    raise ActiveRecord::RecordNotFound, "collection #{params_list[:collection_id].inspect}" if requested.nil?

    @collection = [requested]
    @build_params[:collections] = [requested.title]
  end

  def load_institution_footer
    @global_content[:footer_links] = @institution.institution_links
  end

  # def render_404
  #   respond_to do |format|
  #     format.html { render file: "#{Rails.root}/public/404", layout: "public", status: :not_found }
  #     format.xml  { head :not_found  }
  #     format.any  { head :not_found  }
  #   end
  # end

  def params_list
    list = params[:path].to_s.split('/')
    {
      institution_id: list.shift,
      collection_id: list.shift
    }
  end

  def filter_requests
    head :not_found if params[:format].present? && %w[html js].exclude?(params[:format])
  end
end
