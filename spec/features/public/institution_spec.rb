# frozen_string_literal: true

require 'rails_helper'

RSpec.feature 'Public institution journeys' do
  describe 'the institution landing page', :js do
    scenario 'shows the institution name and its hero copy', :aggregate_failures do
      world = build_content_world
      institution_page = InstitutionPage.new.visit_path(world.institution.slug)

      expect(institution_page.institution_name).to eq(world.institution.name)
      expect(institution_page.hero_title).to eq(world.institution.introductory_text)
    end

    scenario 'lists the collections and transcripts of the institution', :aggregate_failures do
      world = build_content_world
      institution_page = InstitutionPage.new.visit_path(world.institution.slug)

      expect(institution_page.collection_titles).to eq([world.collection.title])
      expect(institution_page.transcript_titles).to eq([world.transcript.title])
    end

    # One world proves nothing about isolation: a second institution with its own
    # published item is what shows the page is filtered to the institution in the
    # path. The other item's absence below only means something because its own
    # page lists it, so the record is visible rather than unpublished.
    # rubocop:disable RSpec/ExampleLength
    scenario 'lists only the items of the institution in the path', :aggregate_failures do
      world = build_content_world
      other = build_content_world

      institution_page = InstitutionPage.new.visit_path(world.institution.slug)

      expect(institution_page.collection_titles).to eq([world.collection.title])
      expect(institution_page.transcript_titles).to eq([world.transcript.title])
      expect(page).not_to have_text(other.transcript.title)

      InstitutionPage.new.visit_path(other.institution.slug)
      expect(page).to have_text(other.transcript.title)
    end
    # rubocop:enable RSpec/ExampleLength

    # One collection per page cannot show the collection facet working: the page has
    # to hold two, each with its own item, so selecting one can be seen to exclude
    # the other.
    # rubocop:disable RSpec/ExampleLength
    scenario 'filters the list to the collection that is selected', :aggregate_failures do
      world = build_content_world
      other = second_collection_with_item(world)

      institution_page = InstitutionPage.new.visit_path(world.institution.slug)
      expect(institution_page.transcript_titles).to contain_exactly(world.transcript.title, other[:title])

      institution_page.filter_by_collection(other[:collection].title).apply_filters
      expect(institution_page.transcript_titles).to eq([other[:title]])
    end
    # rubocop:enable RSpec/ExampleLength

    # A filter that matches nothing is a valid page, not a page that failed to
    # load: `apply_filters` used to wait for a row and would fail here.
    # rubocop:disable RSpec/ExampleLength
    scenario 'shows an empty list when the selected collection has no items', :aggregate_failures do
      world = build_content_world
      empty = create(:collection, institution: world.institution, title: 'Empty collection',
                                  project_uid: world.collection.project_uid)

      institution_page = InstitutionPage.new.visit_path(world.institution.slug)
      expect(institution_page.transcript_titles).to eq([world.transcript.title])

      institution_page.filter_by_collection(empty.title).apply_filters
      expect(institution_page.transcript_titles).to be_empty
      expect(page).to have_no_css(InstitutionPage::TRANSCRIPT_TITLES, text: world.transcript.title)
    end
    # rubocop:enable RSpec/ExampleLength

    # The default order is `randomize_list` (`Transcript.apply_sorting_to_query`),
    # so an ignored selection would still put the expected title first about half
    # the time and the example would pass for the wrong reason. The submitted
    # query is what proves the selection was sent; the full order is what proves
    # it was applied.
    scenario 're-orders the transcripts by title', :aggregate_failures do
      world = world_with_two_transcripts
      institution_page = InstitutionPage.new.visit_path(world.institution.slug)

      institution_page.sort_transcripts('Title (A to Z)').apply_filters

      expect(page).to have_current_path(/sort_by=title_asc/, url: true)
      expect(institution_page.transcript_titles).to eq(['Alpha interview', 'Zulu interview'])
    end

    scenario 're-orders the transcripts by completeness', :aggregate_failures do
      world = world_with_two_transcripts
      institution_page = InstitutionPage.new.visit_path(world.institution.slug)

      institution_page.sort_transcripts('Completeness (most to least)').apply_filters

      expect(page).to have_current_path(/sort_by=percent_completed_desc/, url: true)
      expect(institution_page.transcript_titles).to eq(['Zulu interview', 'Alpha interview'])
    end

    # Submitting the filters a second time reloads the URL the first submission
    # produced, so waiting for the URL to differ would hang on a page that did
    # exactly what was asked.
    # Institution listings render the same partial and share the page size, so
    # they page the same way rather than truncating at 48 with no way forward.
    # rubocop:disable RSpec/ExampleLength
    scenario 'appends the next page when Load more is pressed', :aggregate_failures do
      world = world_with_two_transcripts
      allow(Transcript).to receive(:home_page_size).and_return(1)
      institution_page = InstitutionPage.new.visit_path(world.institution.slug)

      expect(institution_page).to have_load_more
      institution_page.load_more

      expect(institution_page).to have_no_load_more
      expect(page).to have_css(InstitutionPage::TRANSCRIPT_TITLES, count: 2)
    end
    # rubocop:enable RSpec/ExampleLength
  end

  describe 'an unknown path' do
    scenario 'falls through to institutions#index and renders the 404 page', :aggregate_failures do
      # config/routes.rb ends with `match '*path' => 'institutions#index'`, so an
      # unknown path reaches InstitutionsController#index, which raises
      # RecordNotFound for the unknown slug. That has to surface as the app's own
      # 404 page, never as a 500.
      expect(Rails.application.routes.recognize_path('/definitely-not-a-real-path'))
        .to include(controller: 'institutions', action: 'index')

      visit '/definitely-not-a-real-path'

      expect(page.status_code).to eq(404)
      expect(page).to have_css('.exception[data-status="404"]')
    end

    # The institution resolves and only the collection does not, which is the shape
    # a stale inbound link takes. This reached `nil.title` and answered 500 in
    # production; a missing collection is a 404 like a missing institution.
    scenario 'renders the 404 page for an unknown collection of a real institution', :aggregate_failures do
      world = build_content_world

      visit "/#{world.institution.slug}/definitely-not-a-collection"

      expect(page.status_code).to eq(404)
      expect(page).to have_css('.exception[data-status="404"]')
    end

    # Unpublishing is the other way a collection uid stops resolving, and it must read
    # as "gone" rather than as a fault.
    scenario 'renders the 404 page for an unpublished collection', :aggregate_failures do
      world = build_content_world(collection_published: false)

      visit "/#{world.institution.slug}/#{world.collection.uid}"

      expect(page.status_code).to eq(404)
      expect(page).to have_css('.exception[data-status="404"]')
    end
  end

  # A second collection in the same institution with its own published item. Built
  # the way the content world builds one, so the record is publishable rather than
  # invisible for an unrelated reason.
  def second_collection_with_item(world)
    collection = create(:collection, institution: world.institution, title: "Jack's field recordings",
                                     project_uid: world.collection.project_uid)
    transcript = create(:transcript, collection: collection, project_uid: collection.project_uid,
                                     title: 'Field interview', lines: 1, publish: 1,
                                     published_at: Time.current)
    { collection: collection, title: transcript.title }
  end

  # Titles and completion percentages are chosen so the two sort orders disagree:
  # by title Alpha leads, by completeness (most to least) Zulu leads.
  def world_with_two_transcripts
    build_content_world(
      transcript_attributes: { title: 'Alpha interview' },
      extra_transcripts: [{ title: 'Zulu interview', percent_completed: 90 }]
    )
  end
end
