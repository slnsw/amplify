# frozen_string_literal: true
module HomeSearch
  extend ActiveSupport::Concern

  included do
    helper_method :home_page_url
  end

  private

  def sort_params
    params.permit(
      :sort_by, :search,
      :institution,
      :page,
      :per_page,
      :seed,
      themes: [],
      collections: []
    ).reject { |_, v| v.blank? }
  end

  def build_params
    sort_params.reject do |_key, value|
      return true if value.blank?

      if value.is_a?(Array)
        value.first.blank? || value.first == '0'
      end
    end
  end

  # The page the visitor is on and the seed that fixes the order, resolved once so
  # the listing and the "Load more" link cannot disagree about either. It merges
  # into `@build_params` when a controller has already set it, because
  # `InstitutionsController#load_institutions` injects the slug there.
  def home_page_params
    @home_page_params ||= begin
      seed = home_page_seed_param
      page = continuation_expired? ? 1 : Transcript.home_page_number(params)
      (@build_params || build_params).to_h.symbolize_keys.merge(seed: seed, page: page)
    end
  end

  # A seed this application never issued restarts the listing rather than
  # continuing it: appending page N of a different shuffle would repeat or skip.
  def home_page_seed_param
    requested = params[:seed].to_s
    return requested if requested.present? && Transcript.issued_home_page_seed?(requested)

    @continuation_expired = true if requested.present?
    Transcript.home_page_seed
  end

  def continuation_expired?
    @continuation_expired == true
  end

  def home_page_listing
    @home_page_listing ||= TranscriptService.home_page_listing(home_page_params)
  end

  # Both public listings render the same partial and page size, so the state it
  # reads is assigned in one place.
  def assign_home_page_listing
    @build_params = home_page_params
    @continuation_expired = continuation_expired?
    @transcripts = home_page_listing[:items]
    @more = home_page_listing[:more]
    @page = @build_params[:page]
    @seed = @build_params[:seed]
  end

  # An explicit `.html` in the path would override the `format=js` query parameter
  # on the append request, so the path is kept format-free.
  def home_page_url(page)
    path = request.path
    path = path.delete_suffix(".#{params[:format]}") if params[:format].present?
    "#{path}?#{home_page_params.merge(page: page).to_query}"
  end

  def load_institutions
    @institutions = if sort_params[:collections].blank?
                      Institution.published.joins(:collections).order(name: :asc).uniq
                    else
                      Institution.published.order(name: :asc).joins(:collections).
                        where('collections.title in (?)', sort_params[:collections])
                    end
  end

  def load_collections
    collection = Collection.published.with_published_institution.order(title: :asc)

    @collection = if sort_params[:institution].blank?
                    collection
                  else
                    collection.joins(:institution).
                      where('institutions.slug in (?)', sort_params[:institution]).
                      where('institutions.hidden = false')
                  end
  end
end
