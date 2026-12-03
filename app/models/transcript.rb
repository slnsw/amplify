# frozen_string_literal: true

require 'digest/sha1'

# rubocop:disable Metrics/ClassLength
class Transcript < ApplicationRecord
  has_paper_trail
  include ImageSizeValidation
  include UidValidationOnUpdate
  include UidValidation

  mount_uploader :image, ImageUploader
  mount_uploader :audio, AudioUploader
  mount_uploader :script, TranscriptUploader

  after_validation :crop_image, on: :update

  def crop_image
    image.recreate_versions! if !image_changed? && crop_x_changed?
  end

  include PgSearch
  include Publishable

  multisearchable against: %i[title description]
  pg_search_scope :search_default, against: %i[title description]
  pg_search_scope :search_by_title, against: :title

  # TODO: Convert to integer-based enum
  enum :transcript_type, { voicebase: 0, manual: 1, azure: 2 }

  enum :process_status, { started: 'started', completed: 'completed', failed: 'failed' }, prefix: :process

  scope :voicebase_processing_pending, -> { voicebase.where(process_completed_at: nil) }
  scope :not_picked_up_for_voicebase_processing, -> { voicebase.where.not(process_started_at: nil) }
  scope :completed, -> { where(percent_completed: 100) }
  scope :reviewing, -> { where('percent_reviewing > 0 and percent_completed < 100') }
  scope :pending, -> { where('percent_reviewing = 0 and percent_completed < 100') }

  validates :uid, presence: true, uniqueness: true
  validates :vendor, presence: true
  validate :image_size_restriction
  validate :uid_not_changed

  belongs_to :collection, optional: true
  belongs_to :vendor, optional: true
  belongs_to :transcript_status, optional: true
  has_many :transcript_lines, dependent: :destroy
  has_many :transcript_edits, dependent: :destroy
  has_many :transcript_speakers, dependent: :destroy

  attribute :audio_item_url_title, :string, default: 'View audio in Library catalogue'
  attribute :image_item_url_title, :string, default: 'View image in Library catalogue'

  before_destroy :mark_home_page_cache_stale
  after_save :process_speech_to_text_for_audio_file
  after_commit :clear_cached_home_page

  def self.seconds_per_line
    5
  end

  # The flag is set before the save: `after_commit` runs as soon as the write
  # commits, which for a save with no enclosing transaction is inside `update!`.
  def publish!
    mark_home_page_cache_stale
    update!(published_at: Time.current, publish: true)
  end

  def unpublish!
    mark_home_page_cache_stale
    update!(published_at: nil, publish: false)
  end

  def mark_home_page_cache_stale
    @home_page_cache_stale = true
  end

  # Clearing the cache inside the save's transaction leaves a window: a concurrent
  # homepage request repopulates it from the rows that are still the old ones, and
  # that listing then survives its whole 15-minute lifetime. This runs once the new
  # rows are visible.
  def clear_cached_home_page
    return unless @home_page_cache_stale

    @home_page_cache_stale = false
    self.class.clear_home_page_cache
  end

  def transcription_conventions
    collection&.institution&.transcription_conventions
  end

  # speakers getters and setters used to manage the transcript_speakers
  # when creating or editing a transcript
  def speakers
    return '' if transcript_speakers.blank?

    "#{transcript_speakers.includes(:speaker).pluck(:name).join('; ')}; "
  end

  def speakers=(params)
    return unless valid?

    ActiveRecord::Base.transaction do
      # remove the exist transcript speakers
      transcript_speakers.destroy_all

      # replace the transcript speakers with the new or revised selection
      params.split(';').compact_blank.each do |name|
        transcript_speakers.build(
          speaker_id: Speaker.find_or_create_by(name: name.strip).id,
          collection_id: collection.id,
          project_uid: project_uid
        )
      end
    end
  end

  def to_param
    uid
  end

  def self.edited
    Transcript.joins(:transcript_edits).distinct
  end

  def self.get_by_user_edited(user_id)
    Transcript
      .joins(:transcript_edits)
      .where(transcript_edits: { user_id: user_id }).distinct
  end

  def self.get_for_export(project_uid, collection_uid: false)
    if collection_uid
      get_for_export_with_collection(project_uid, collection_uid)
    else
      get_for_export_without_collection(project_uid)
    end
  end

  def self.get_for_export_with_collection(project_uid, collection_uid)
    Transcript
      .select('transcripts.*, collections.uid AS collection_uid')
      .joins('INNER JOIN collections ON collections.id = transcripts.collection_id')
      .where(
        'transcripts.lines > 0 AND transcripts.project_uid = :project_uid AND ' \
        'transcripts.is_published = :is_published AND collections.uid = :collection_uid',
        { project_uid: project_uid, is_published: 1, collection_uid: collection_uid }
      )
  end

  def self.get_for_export_without_collection(project_uid)
    Transcript
      .select("transcripts.*, COALESCE(collections.uid, '') as collection_uid")
      .joins('LEFT OUTER JOIN collections ON collections.id = transcripts.collection_id')
      .where(
        'transcripts.lines > 0 AND transcripts.project_uid = :project_uid AND ' \
        'transcripts.is_published = :is_published',
        { project_uid: project_uid, is_published: 1 }
      )
  end

  def self.sort_string(sort)
    sort_options = {
      'title_asc' => "#{NATURAL_TITLE_KEY} asc, transcripts.id asc",
      'title_desc' => "#{NATURAL_TITLE_KEY} desc, transcripts.id desc",
      'percent_completed_desc' =>
        'transcripts.percent_completed desc, transcripts.percent_edited desc, transcripts.id asc',
      'percent_completed_asc' =>
        'transcripts.percent_completed asc, transcripts.percent_edited, transcripts.id asc',
      'duration_asc' => 'transcripts.duration asc, transcripts.id',
      'duration_desc' => 'transcripts.duration desc, transcripts.id desc',
      'collection_id_asc' => 'collections.title asc, transcripts.id'
    }
    sort_options[sort]
  end

  def self.get_for_home_page(params)
    home_page_listing(params)[:items]
  end

  def self.home_page_number(params)
    params[:page].to_s.to_i.clamp(1, HOME_PAGE_MAX)
  end

  # One page of the listing and whether another exists, cached together so the
  # "Load more" button cannot disagree with the rows the visitor was served.
  def self.home_page_listing(params)
    seed = params[:seed].presence || home_page_seed
    page = home_page_number(params)
    key = home_page_cache_key(params.merge(seed: seed, page: page))

    Rails.cache.fetch(key, expires_in: HOME_PAGE_CACHE_TTL) do
      query = apply_filters_to_query(build_base_query_for_home_page, params)
      items, more = home_page_page(query, params, page: page, seed: seed)
      { items: items, more: more }
    end
  end

  # Every cached homepage listing sits under this prefix, so the entries a bump
  # supersedes are identifiable from their name even though nothing deletes them.
  HOME_PAGE_CACHE_PREFIX = "#{ENV.fetch('PROJECT_ID', nil)}:Transcript:get_for_home_page".freeze

  # The token every entry key embeds. Not an entry itself: nothing reads it with a TTL.
  HOME_PAGE_CACHE_VERSION_KEY = "#{HOME_PAGE_CACHE_PREFIX}:version".freeze

  # What keys are built from before anything has ever been invalidated.
  HOME_PAGE_CACHE_DEFAULT_VERSION = '0'

  # One window for both the cache entry and the ordering seed, so the order a
  # visitor pages through is the order that was cached for them.
  HOME_PAGE_CACHE_TTL = 15.minutes
  HOME_PAGE_DEFAULT_SIZE = 48
  # Bounds a page number from the query string: beyond this the offset is past
  # anything the listing holds, and a huge value overflows Array#slice.
  HOME_PAGE_MAX = 10_000

  def self.home_page_cache_key(params)
    "#{HOME_PAGE_CACHE_PREFIX}:#{home_page_cache_version}:#{Digest::SHA1.hexdigest(params.to_s)}"
  end

  def self.home_page_cache_version
    Rails.cache.read(HOME_PAGE_CACHE_VERSION_KEY) || HOME_PAGE_CACHE_DEFAULT_VERSION
  end

  # Invalidate by moving every key forward rather than by deleting entries:
  # `delete_matched` is a SCAN over the whole keyspace, and publish, unpublish and
  # destroy each issued one, so a bulk publish issued a scan per record. The
  # superseded entries are left to expire on HOME_PAGE_CACHE_TTL.
  #
  # The token is minted, never derived from anything already stored. Reading the
  # token and writing back a successor is not atomic, and a writer that read before
  # another invalidation landed would put the older token back afterwards — making
  # the entries cached under it reachable again. A minted token was never in force
  # before this call, so nothing can be cached under it.
  #
  # Written through `Rails.cache.write` rather than a store-specific primitive, and
  # without an expiry: a store that serialises its values - redis_cache_store does -
  # cannot read back a value written by something that bypasses that, and a token
  # that lapsed would name entries cached before the first invalidation.
  def self.clear_home_page_cache
    token = SecureRandom.hex(8)
    Rails.cache.write(HOME_PAGE_CACHE_VERSION_KEY, token, expires_in: nil)
    token
  end

  def self.build_base_query_for_home_page
    Transcript.includes(collection: [:institution])
              .select('transcripts.*, COALESCE(collections.title, \'\') as collection_title')
              .joins('LEFT OUTER JOIN collections ON collections.id = transcripts.collection_id')
              .joins('LEFT OUTER JOIN institutions ON institutions.id = collections.institution_id')
              .where(
                'transcripts.lines > 0 AND transcripts.project_uid = :project_uid AND ' \
                'transcripts.published_at is NOT NULL and collections.published_at is NOT NULL',
                { project_uid: ENV.fetch('PROJECT_ID', nil) }
              )
              .where(institutions: { hidden: false })
  end

  def self.apply_filters_to_query(query, params)
    # scope by collection
    query = query.where(collections: { title: params[:collections] }) if params[:collections].present?

    # scope by institution
    query = query.where(institutions: { slug: params[:institution] }) if params[:institution].present?

    # scope for theme
    query = apply_theme_filter(query, params[:themes]) if params[:themes].present?

    # search text
    query = apply_search_filter(query, params[:search]) if params[:search].present?

    query
  end

  # `EXISTS` rather than a join: a collection tagged with two of the selected
  # themes used to emit one row per matching tag, so LIMIT/OFFSET counted the
  # same transcript twice and a page could hold fewer items than it promised.
  def self.apply_theme_filter(query, themes)
    query.where(
      'EXISTS (SELECT 1 FROM taggings INNER JOIN tags ON tags.id = taggings.tag_id ' \
      "WHERE taggings.taggable_type = 'Collection' AND taggings.taggable_id = collections.id " \
      'AND taggings.context = :context AND tags.name IN (:themes))',
      { context: 'themes', themes: themes }
    )
  end

  def self.apply_search_filter(query, search_term)
    query.where(
      'transcripts.title ILIKE :search or transcripts.description ILIKE :search',
      search: "%#{search_term}%"
    )
  end

  # A tokenised view of the title, so digit runs sort numerically ("Track 2"
  # before "Track 10"). A run is encoded as a fixed-width length prefix plus its
  # digits with leading zeros removed, so runs longer than any pad width still
  # order by magnitude. Inline because `db/schema.rb` cannot carry the function a
  # `create_function` migration would need, and CI builds the test database from
  # that schema. `.to_a` keeps a relation out of the cache: it would marshal as SQL.
  NATURAL_TITLE_KEY = <<~SQL.squish.freeze
    (SELECT string_agg(CASE WHEN token[1] ~ '^[0-9]+$'
                            THEN lpad(length(ltrim(token[1], '0'))::text, 10, '0') || ltrim(token[1], '0')
                            ELSE token[1] END, '' ORDER BY ord)
       FROM regexp_matches(transcripts.title, '([0-9]+|[^0-9]+)', 'g') WITH ORDINALITY AS tokens(token, ord))
  SQL

  # Asking for one row beyond the page answers "is there another page" without a
  # second query.
  def self.home_page_page(query, params, page:, seed:)
    offset = (page - 1) * home_page_size
    rows = home_page_rows(query, params, offset: offset, seed: seed)
    [rows.first(home_page_size), rows.size > home_page_size]
  end

  # `sort_string` only ever returns a value from its fixed map, never a request
  # parameter, which is why the raw `order` may go through `Arel.sql`.
  def self.home_page_rows(query, params, offset:, seed:)
    order = sort_string(params[:sort_by])
    return randomize_list(query, seed: seed, offset: offset, limit: home_page_size + 1).to_a if order.nil?

    query.order(Arel.sql(order)).offset(offset).limit(home_page_size + 1).to_a
  end

  def self.randomize_list(query, seed: home_page_seed, offset: 0, limit: home_page_size)
    query.order(seeded_random_order(seed)).offset(offset).limit(limit)
  end

  # A shuffle that survives pagination: every page of one window hashes the same
  # seed into the order, so page two continues page one instead of re-rolling it.
  def self.seeded_random_order(seed)
    Arel.sql("md5(transcripts.id::text || #{ActiveRecord::Base.connection.quote(seed.to_s)})")
  end

  def self.home_page_seed(time = Time.current)
    Digest::SHA1.hexdigest("home-page:#{time.to_i / HOME_PAGE_CACHE_TTL.to_i}")
  end

  # A client may only continue a window this application issued: the current one
  # and enough previous ones for a long paging session to finish. Anything else
  # would mint a cache entry per arbitrary string.
  SEED_WINDOWS_BACK = 2

  def self.issued_home_page_seeds(time = Time.current)
    (0..SEED_WINDOWS_BACK).map { |back| home_page_seed(time - (back * HOME_PAGE_CACHE_TTL)) }
  end

  def self.issued_home_page_seed?(seed)
    issued_home_page_seeds.include?(seed.to_s)
  end

  # The homepage renders one page of items; `transcriptsPerPage` is what the project
  # sets, and the same value the older `get_for_homepage` path paginated by.
  def self.home_page_size
    project = Project.getActive
    configured = project && project[:data]['transcriptsPerPage'].to_i
    configured.to_i.positive? ? configured : HOME_PAGE_DEFAULT_SIZE
  end

  def self.get_for_homepage(page = 1, options = {})
    page ||= 1
    str_order = sort_string(options)
    per_page = home_page_size
    Rails.cache.fetch("#{ENV.fetch('PROJECT_ID', nil)}/transcripts/#{page}/#{per_page}/#{options[:order]}",
                      expires_in: 10.minutes) do
      query = base_homepage_query(page, per_page)
      query = query.order(Arel.sql(str_order)) if str_order
      query
    end
  end

  def self.base_homepage_query(page, per_page)
    Transcript
      .select('transcripts.*, COALESCE(collections.title, \'\') as collection_title')
      .joins('LEFT OUTER JOIN collections ON collections.id = transcripts.collection_id')
      .where(
        'transcripts.lines > 0 AND transcripts.project_uid = :project_uid AND transcripts.is_published = :is_published',
        { project_uid: ENV.fetch('PROJECT_ID', nil), is_published: 1 }
      )
      .paginate(page: page, per_page: per_page)
  end

  def self.get_for_download_by_vendor(vendor_uid, project_uid)
    vendor = Vendor.find_by(uid: vendor_uid)
    Transcript.joins(:collection)
              .where(
                'transcripts.vendor_id = :vendor_id AND transcripts.lines <= 0 AND ' \
                'collections.vendor_identifier != :empty AND transcripts.vendor_identifier != :empty AND ' \
                'transcripts.project_uid = :project_uid',
                { vendor_id: vendor[:id], empty: '', project_uid: project_uid }
              )
  end

  def self.get_for_update_by_vendor(vendor_uid, project_uid)
    vendor = Vendor.find_by(uid: vendor_uid)
    Transcript.joins(:collection)
              .where(
                'transcripts.vendor_id = :vendor_id AND collections.vendor_id = :vendor_id AND ' \
                'collections.vendor_identifier != :empty AND transcripts.vendor_identifier != :empty AND ' \
                'transcripts.project_uid = :project_uid',
                { vendor_id: vendor[:id], empty: '', project_uid: project_uid }
              )
  end

  def self.get_for_upload_by_vendor(vendor_uid, project_uid)
    vendor = Vendor.find_by(uid: vendor_uid)
    Transcript.joins(:collection)
              .where(
                'transcripts.vendor_id = :vendor_id AND transcripts.vendor_identifier = :empty AND ' \
                'collections.vendor_id = :vendor_id AND transcripts.lines <= 0 AND ' \
                'collections.vendor_identifier != :empty AND transcripts.project_uid = :project_uid',
                { vendor_id: vendor[:id], empty: '', project_uid: project_uid }
              )
  end

  # The bulk-download API's batch, deliberately not `transcriptsPerPage`: that
  # setting is the public page size, and this API's clients expect this batch.
  TRANSCRIPT_FILES_PER_PAGE = 500

  def self.get_updated_after(date, page = 1, _options = {})
    page ||= 1
    per_page = TRANSCRIPT_FILES_PER_PAGE

    Transcript
      .select('transcripts.*, COALESCE(collections.uid, \'\') AS collection_uid')
      .joins('LEFT OUTER JOIN collections ON collections.id = transcripts.collection_id')
      .where(
        'transcripts.lines > 0 AND transcripts.project_uid = :project_uid AND ' \
        'transcripts.is_published = :is_published AND transcripts.updated_at > :update_after',
        { project_uid: ENV.fetch('PROJECT_ID', nil), is_published: 1, update_after: date }
      )
      .distinct
      .order('updated_at DESC, transcripts.id DESC')
      .paginate(page: page, per_page: per_page)
  end

  def self.sortable_fields
    %w[percent_completed duration title collection_id]
  end

  # Incrementally update transcript stats based on line delta
  def delta(line_status_id_before, line_status_id_after, statuses = nil)
    return if lines <= 0

    statuses ||= TranscriptLineStatus.allCached
    changed, new_lines_edited, new_lines_completed, new_lines_reviewing =
      delta_line_counts(
        line_status_id_before,
        line_status_id_after,
        statuses
      )
    return unless changed

    update_delta_stats(new_lines_edited, new_lines_completed, new_lines_reviewing)
  end

  def update_delta_stats(new_lines_edited, new_lines_completed, new_lines_reviewing)
    percents = calculate_percents(new_lines_edited, new_lines_completed, new_lines_reviewing)
    update(
      lines_edited: new_lines_edited,
      lines_completed: new_lines_completed,
      lines_reviewing: new_lines_reviewing,
      percent_edited: percents[:edited],
      percent_completed: percents[:completed],
      percent_reviewing: percents[:reviewing]
    )
  end

  def calculate_percents(edited, completed, reviewing)
    {
      edited: percent_count(edited),
      completed: percent_count(completed),
      reviewing: percent_count(reviewing)
    }
  end

  def delta_line_counts(line_status_id_before, line_status_id_after, statuses)
    new_lines_completed = lines_completed
    new_lines_edited = lines_edited
    new_lines_reviewing = lines_reviewing
    before_status = statuses.find { |s| s[:id] == line_status_id_before }
    after_status = statuses.find { |s| s[:id] == line_status_id_after }

    # Use a helper to DRY up the repeated logic
    changed, new_lines_edited = delta_status_count(
      before_status, after_status, 'editing', new_lines_edited
    )
    changed, new_lines_completed = delta_status_count(
      before_status, after_status, 'completed', new_lines_completed, changed: changed
    )
    changed, new_lines_reviewing = delta_status_count(
      before_status, after_status, 'reviewing', new_lines_reviewing, changed: changed
    )
    [changed, new_lines_edited, new_lines_completed, new_lines_reviewing]
  end

  # rubocop:disable Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
  def delta_status_count(before_status, after_status, status_name, count, changed: false)
    # Early return for increment
    if (!before_status || before_status.name != status_name) && after_status&.name == status_name
      return [true,
              count + 1]
    end
    # Early return for decrement
    if before_status&.name == status_name && (!after_status || after_status.name != status_name)
      return [true,
              count - 1]
    end

    [changed, count]
    # rubocop:enable Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
    # rubocop:enable Metrics/ClassLength
  end

  def get_users_contributed_count(edits = [])
    if edits.length.positive?
      edits.collect do |edit|
        if edit.user_id.positive?
          edit.user_id.to_s
        else
          edit.session_id
        end
      end.uniq.length
    else
      TranscriptEdit
        .select("CASE WHEN user_id=0 THEN session_id ELSE to_char(user_id, '999999999999999') END")
        .where(transcript_id: id).distinct.count
    end
  end

  def load_from_hash(contents)
    transcript_lines = _get_lines_from_hash(contents)

    if transcript_lines.length.positive?
      process_transcript_lines(transcript_lines, contents)
    elsif contents['audio_files']&.length&.positive?
      handle_processing_transcript(contents)
    else
      handle_no_audio_recognized
    end
  end

  def process_transcript_lines(transcript_lines, contents)
    # remove existing lines
    TranscriptLine.where(transcript_id: id).destroy_all

    # create the lines
    TranscriptLine.create(transcript_lines)

    # update transcript
    transcript_status = TranscriptStatus.find_by(name: 'transcript_downloaded')
    transcript_duration = _get_duration_from_hash(contents)
    vendor_audio_urls = _get_audio_urls_from_hash(contents)

    update(lines: transcript_lines.length, transcript_status_id: transcript_status[:id],
           duration: transcript_duration, vendor_audio_urls: vendor_audio_urls,
           transcript_retrieved_at: DateTime.now)
    Rails.logger.debug { "Created #{transcript_lines.length} lines from transcript #{uid}" }
  end

  def handle_processing_transcript(contents)
    transcript_status = TranscriptStatus.find_by(name: 'transcript_processing')
    update(transcript_status_id: transcript_status[:id])
    Rails.logger.debug do
      "Transcript #{uid} still processing with status: #{contents['audio_files'][0]['current_status']}"
    end
  end

  def handle_no_audio_recognized
    Rails.logger.debug { "Transcript #{uid} still processing (no audio file found)" }
  end

  def load_from_webvtt(webvtt)
    transcript_lines = _get_lines_from_webvtt(webvtt)
    process_webvtt_lines(transcript_lines, webvtt) if transcript_lines.length.positive?
    cleanup_speakers_and_assign(webvtt)
  end

  def process_webvtt_lines(transcript_lines, webvtt)
    TranscriptLine.where(transcript_id: id).destroy_all
    TranscriptLine.create(transcript_lines)
    transcript_status = TranscriptStatus.find_by(name: 'transcript_downloaded')
    transcript_duration = _get_duration_from_webvtt(webvtt)
    update(lines: transcript_lines.length, transcript_status_id: transcript_status[:id],
           duration: transcript_duration, transcript_retrieved_at: DateTime.now)
    Rails.logger.debug { "Created #{transcript_lines.length} lines from transcript #{uid}" }
  end

  def cleanup_speakers_and_assign(webvtt)
    speaker_ids = TranscriptSpeaker.where(transcript_id: id).pluck(:speaker_id)
    Speaker.where(id: speaker_ids).delete_all
    TranscriptSpeaker.where(transcript_id: id).destroy_all
    _get_speakers_webvtt(webvtt)
  end

  def recalculate
    return if lines <= 0

    edited_lines = TranscriptLine.getEditedByTranscriptId(id)
    statuses = TranscriptLineStatus.allCached

    line_counts = calculate_line_counts(edited_lines, statuses)
    users_contributed_count = get_users_contributed_count

    update_transcript_statistics(line_counts, users_contributed_count)
  end

  def calculate_line_counts(edited_lines, statuses)
    completed_status = statuses.find { |s| s[:name] == 'completed' }
    reviewing_status = statuses.find { |s| s[:name] == 'reviewing' }
    completed_lines = filter_lines_by_status(edited_lines, completed_status)
    reviewing_lines = filter_lines_by_status(edited_lines, reviewing_status)
    {
      edited: edited_lines.length,
      completed: completed_lines.length,
      reviewing: reviewing_lines.length
    }
  end

  def filter_lines_by_status(lines, status)
    return [] unless status

    lines.select { |s| s[:transcript_line_status_id] == status[:id] }
  end

  def update_transcript_statistics(line_counts, users_contributed_count)
    percent_edited_count = percent_count(line_counts[:edited])
    percent_completed_count = percent_count(line_counts[:completed])
    percent_reviewing_count = percent_count(line_counts[:reviewing])
    update(
      lines_edited: line_counts[:edited], lines_completed: line_counts[:completed],
      lines_reviewing: line_counts[:reviewing], percent_edited: percent_edited_count,
      percent_completed: percent_completed_count, percent_reviewing: percent_reviewing_count,
      users_contributed: users_contributed_count
    )
  end

  def percent_count(count)
    (1.0 * count / lines * 100).round.to_i
  end

  def self.search(options)
    options[:page] ||= 1
    project = Project.getActive
    per_page = calculate_per_page(project)
    sort_order, sort_by = determine_sort_options(options)

    transcripts = build_search_query(options)
    transcripts = apply_search_filters(transcripts, options, per_page)
    transcripts.order("transcripts.#{sort_by} #{sort_order}")
  end

  def self.calculate_per_page(project)
    per_page = 500
    per_page = project[:data]['transcriptsPerPage'].to_i if project && project[:data]['transcriptsPerPage']
    per_page
  end

  def self.determine_sort_options(options)
    sort_order = 'ASC'
    sort_order = 'DESC' if options[:order].present? && options[:order].downcase == 'desc'
    options[:sort_by] ||= 'title'
    sort_by = options[:sort_by]
    sort_by = 'percent_completed' if sort_by.present? && sort_by == 'completeness'
    sort_by = 'title' unless Transcript.sortable_fields.include? sort_by
    [sort_order, sort_by]
  end

  def self.build_search_query(options)
    if options[:q].present?
      build_deep_search_query(options)
    else
      build_normal_search_query(options)
    end
  end

  def self.build_deep_search_query(options)
    transcripts = TranscriptLine
                  .select(
                    'transcripts.*, COALESCE(collections.title, \'\') AS collection_title, ' \
                    'transcript_lines.guess_text, transcript_lines.original_text, ' \
                    'transcript_lines.start_time, transcript_lines.transcript_id'
                  )
                  .joins('INNER JOIN transcripts ON transcripts.id = transcript_lines.transcript_id')
                  .joins('LEFT OUTER JOIN collections ON collections.id = transcripts.collection_id')
                  .joins('INNER JOIN institutions ON institutions.id = collections.institution_id')
    transcripts.search_by_all_text(options[:q])
  end

  def self.build_normal_search_query(options)
    transcripts = Transcript
                  .select(
                    'transcripts.*, COALESCE(collections.title, \'\') as collection_title, ' \
                    '\'\' AS guess_text, \'\' AS original_text, 0 AS start_time'
                  )
                  .joins('LEFT OUTER JOIN collections ON collections.id = transcripts.collection_id')
                  .joins('INNER JOIN institutions ON institutions.id = collections.institution_id')

    transcripts = transcripts.search_default(options[:q]) if options[:q].present?
    transcripts
  end

  def self.apply_search_filters(transcripts, options, per_page)
    transcripts = base_search_filters(transcripts, options, per_page)
    transcripts = apply_collection_filter(transcripts, options[:collection_id]) if options[:collection_id].present?
    transcripts = apply_institution_filter(transcripts, options[:institution_id]) if options[:institution_id].present?
    transcripts = apply_theme_search_filter(transcripts, options[:theme]) if options[:theme].present?
    transcripts
  end

  def self.base_search_filters(transcripts, options, per_page)
    transcripts.where.not(transcripts: { published_at: nil })
               .where.not(collections: { published_at: nil })
               .where(transcripts: { project_uid: ENV.fetch('PROJECT_ID', nil) })
               .paginate(page: options[:page], per_page: per_page)
  end

  def self.apply_collection_filter(transcripts, collection_id)
    transcripts.where(transcripts: { collection_id: collection_id })
  end

  def self.apply_institution_filter(transcripts, institution_id)
    transcripts.where(institutions: { id: institution_id.to_i })
  end

  def self.apply_theme_search_filter(transcripts, theme)
    transcripts.joins(
      'inner join taggings on taggings.taggable_id = collections.id ' \
      'inner join tags on tags.id = taggings.tag_id'
    ).where(tags: { name: theme })
  end

  def update_from_hash(contents)
    vendor_audio_urls = _get_audio_urls_from_hash(contents)
    update(vendor_audio_urls: vendor_audio_urls)
  end

  def update_users_contributed(edits = [])
    users_contributed_count = get_users_contributed_count(edits)

    return unless users_contributed_count != users_contributed

    update(users_contributed: users_contributed_count)
  end

  def _get_audio_urls_from_hash(contents)
    audio_urls = []
    audio_urls = contents['audio_files'][0]['url'].to_json if contents['audio_files']&.length&.positive?
    audio_urls
  end

  def _get_duration_from_hash(contents)
    audio_duration = 0
    if contents['audio_files']&.length&.positive? && contents['audio_files'][0]['duration']
      audio_duration = contents['audio_files'][0]['duration'].to_i
    end
    audio_duration
  end

  def _get_duration_from_webvtt(webvtt)
    duration = 0
    duration = (webvtt.cues.last.end_in_sec * 1000).to_i unless webvtt.cues.empty?
    duration
  end

  def _get_lines_from_hash(contents)
    transcript_lines = []
    return transcript_lines unless valid_audio_content?(contents)

    raw_lines = contents['audio_files'][0]['transcript']['parts']
    build_transcript_lines_from_raw(raw_lines)
  end

  def valid_audio_content?(contents)
    contents['audio_files']&.length&.positive? &&
      contents['audio_files'][0]['transcript'] &&
      contents['audio_files'][0]['transcript']['parts']&.length&.positive?
  end

  def build_transcript_lines_from_raw(raw_lines)
    transcript_lines = []
    raw_lines.each_with_index do |raw_line, i|
      transcript_lines << {
        transcript_id: id,
        start_time: (raw_line['start_time'].to_f * 1000).to_i,
        end_time: (raw_line['end_time'].to_f * 1000).to_i,
        original_text: raw_line['text'],
        sequence: i,
        speaker_id: raw_line['speaker_id'].to_i
      }
    end
    transcript_lines
  end

  def _get_lines_from_webvtt(webvtt)
    transcript_lines = []
    webvtt.cues.each_with_index do |cue, i|
      # Remove speakers from lines
      text = cue.text.gsub(/^<v [^>]*>[ ]*/, '')
      # Add to lines
      transcript_lines << {
        transcript_id: id,
        start_time: (cue.start_in_sec * 1000).to_i,
        end_time: (cue.end_in_sec * 1000).to_i,
        original_text: text,
        sequence: i
      }
    end
    transcript_lines
  end

  def _get_speakers_webvtt(webvtt)
    speakers = []
    webvtt.cues.each_with_index do |cue, i|
      process_speaker_from_cue(cue, i, speakers)
    end
  end

  def process_speaker_from_cue(cue, sequence, speakers)
    speaker_match = /^<v ([^>]*)>[ ]*.*/.match(cue.text)
    return if speaker_match.nil? || speaker_match.captures.empty?

    speaker_name = speaker_match.captures.first
    speaker = find_or_create_speaker(speaker_name, speakers)
    update_line_with_speaker(sequence, speaker)
  end

  def find_or_create_speaker(speaker_name, speakers)
    speaker = speakers.find { |s| s[:name] == speaker_name }

    if speaker.nil?
      speaker = Speaker.create(name: speaker_name)
      create_transcript_speaker(speaker)
      speakers << speaker
    end

    speaker
  end

  def create_transcript_speaker(speaker)
    TranscriptSpeaker.create(
      speaker_id: speaker.id, transcript_id: id,
      collection_id: collection_id, project_uid: project_uid
    )
  end

  def update_line_with_speaker(sequence, speaker)
    line = TranscriptLine.getByTranscriptSequence(id, sequence)
    line.update(speaker_id: speaker.id) if line && speaker
  end

  def process_speech_to_text_for_audio_file
    # no change? no process
    return unless audio.identifier && saved_change_to_attribute?(:audio) && !process_started?

    Azure::SpeechToTextJob.perform_later(id) if azure?
  end

  # Public: Returns the disk usage for this transcript.
  def disk_usage
    Rails.cache.fetch("Transcript:disk_usage:#{id}", expires_in: 23.hours) do
      {
        image: image.size,
        audio: audio.size,
        script: script.size
      }
    end
  end

  # If the image has a cropped version we display it, otherwise we display the original image.
  def image_cropped_thumb_url
    # If transcript has an uploaded image, use it (cropped if crop coords exist)
    if image.present?
      crop_x.present? ? image_url(:cropped_thumb) : image_url
    else
      # Fallback to collection image if no transcript image
      collection&.image_url
    end
  end
end
