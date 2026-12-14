# frozen_string_literal: true

require 'rails_helper'

RSpec.feature 'Home page', :js do
  # The item renders a fallback element when it has no image, so simply finding
  # `.transcript_item__image` says nothing about a thumbnail. This requires the
  # `<img>` to exist with a `src`, then requires the browser to have finished
  # loading that exact URL: the element alone passes on a 404.
  scenario 'lists a published transcript with its title and image', :aggregate_failures, :smoke do
    world = build_content_world
    visit root_path

    expect(page).to have_text(world.transcript.title)
    expect(page).to have_css('img.transcript_item__image[src]', minimum: 1)
    expect(loaded_image_status(thumbnail_url)).to eq(200)
  end

  scenario 'shows the empty state when nothing is published' do
    build_content_world(published: false)
    visit root_path
    expect(page).to have_text('No transcripts found, please make another selection.')
  end

  # The empty state above unpublishes the collection as well, so it reads the
  # same whether or not the homepage filters the item itself: the collection
  # filter is enough to hide it. This keeps the collection published and
  # unpublishes only the item, which is the transcript-level check.
  scenario 'hides an unpublished item whose collection is published', :aggregate_failures do
    world = build_content_world(published: false, collection_published: true)
    visit root_path
    expect(page).to have_text('No transcripts found, please make another selection.')
    expect(page).not_to have_text(world.transcript.title)
  end

  # The button has to append to what is already on the page and then disappear;
  # a page that replaced its list would still show two titles.
  # rubocop:disable RSpec/ExampleLength
  scenario 'appends the next page when Load more is pressed', :aggregate_failures do
    build_content_world(
      transcript_attributes: { title: 'Alpha transcript' },
      extra_transcripts: [{ title: 'Zulu transcript' }]
    )
    allow(Transcript).to receive(:home_page_size).and_return(1)
    home = HomePage.new.visit_path

    expect(home.transcript_titles.size).to eq(1)
    expect(home).to have_load_more

    home.load_more

    expect(home).to have_no_load_more
    expect(page).to have_css('.transcript_item__title', count: 2)
  end

  # `legacyThumbnails` rewrites an `<img>` into a background-image div for browsers
  # without `object-fit`, and it ran once on ready - so the rows Load more appended
  # kept their `<img>` and rendered stretched in those browsers. Overriding the
  # feature test is how a browser without `object-fit` is available here.
  scenario 'applies the object-fit fallback to appended thumbnails', :aggregate_failures do
    build_content_world(
      transcript_attributes: { title: 'Alpha transcript' },
      extra_transcripts: [{ title: 'Zulu transcript' }]
    )
    allow(Transcript).to receive(:home_page_size).and_return(1)
    home = HomePage.new.visit_path

    page.execute_script('window.Modernizr = { testProp: function() { return false; } };')
    home.load_more

    expect(page).to have_css('a.transcript_item[title="Zulu transcript"] .transcript_item__image.object-fit-compat')
    expect(page).to have_no_css('a.transcript_item[title="Zulu transcript"] img.transcript_item__image')
  end

  # A Cmd/Ctrl-click means "open this in a new tab". The handler cancels the default
  # navigation for every click it sees, so without a guard that gesture does nothing:
  # the href is never followed and the list is appended in the current tab instead.
  # The href is lifted for the duration of the check so no tab opens and what is
  # asserted is the handler's decision rather than the driver's navigation.
  scenario 'leaves a modified click to the browser' do
    build_content_world(
      transcript_attributes: { title: 'Alpha transcript' },
      extra_transcripts: [{ title: 'Zulu transcript' }]
    )
    allow(Transcript).to receive(:home_page_size).and_return(1)
    HomePage.new.visit_path

    default_prevented = page.evaluate_script(<<~JS)
      (function () {
        var link = document.querySelector('[data-load-more]');
        var href = link.getAttribute('href');
        link.removeAttribute('href');
        var event = new MouseEvent('click', { bubbles: true, cancelable: true, ctrlKey: true });
        link.dispatchEvent(event);
        link.setAttribute('href', href);
        return event.defaultPrevented;
      })();
    JS

    expect(default_prevented).to be(false)
  end

  # The wrapper's class is what the stylesheet keys the spinner off, and the label
  # is read out of the DOM the same way a visitor sees it, so both are asserted from
  # one synchronous snapshot taken while the request is still in flight.
  scenario 'shows the next page is loading while the request is in flight', :aggregate_failures do
    build_content_world(
      transcript_attributes: { title: 'Alpha transcript' },
      extra_transcripts: [{ title: 'Zulu transcript' }]
    )
    allow(Transcript).to receive(:home_page_size).and_return(1)
    HomePage.new.visit_path

    state = page.evaluate_script(<<~JS)
      (function () {
        var link = document.querySelector('[data-load-more]');
        link.click();
        var wrapper = link.closest('.load-more');
        var spinner = link.querySelector('.load-more__spinner');
        var label = link.querySelector('.load-more__label');
        return {
          loading: wrapper.classList.contains('is-loading'),
          busy: wrapper.getAttribute('aria-busy'),
          label: label ? label.textContent : null,
          spinnerDisplay: spinner ? window.getComputedStyle(spinner).display : null,
          spinnerWidth: spinner ? spinner.getBoundingClientRect().width : 0
        };
      })();
    JS

    expect(state['loading']).to be(true)
    expect(state['busy']).to eq('true')
    expect(state['label']).to eq('Loading..')
    # A flex item blockifies, so the keyword says nothing about visibility; what
    # proves the stylesheet applied is that the spinner has been given a box.
    expect(state['spinnerDisplay']).not_to eq('none')
    expect(state['spinnerWidth']).to be > 0
  end

  # The button sets a line-height for centring text, so a spinner aligned to the
  # baseline and a label left on it do not share a centre: measured at 10.4px apart,
  # with the text overflowing the button's bottom edge by 3.4px. Asserting the two
  # midpoints rather than a pixel offset in the stylesheet is what makes this a
  # behaviour, so a change to either the font size or the button's metrics cannot
  # silently pull them apart again.
  scenario 'aligns the spinner with the loading label', :aggregate_failures do
    build_content_world(
      transcript_attributes: { title: 'Alpha transcript', description: 'Alpha description' },
      extra_transcripts: [{ title: 'Zulu transcript', description: 'Zulu description' }]
    )
    allow(Transcript).to receive(:home_page_size).and_return(1)
    HomePage.new.visit_path

    geometry = page.evaluate_script(<<~JS)
      (function () {
        window.realAjax = $.ajax;
        $.ajax = function () { return $.Deferred().promise(); };
        document.querySelector('[data-load-more]').click();
        var link = document.querySelector('[data-load-more]');
        var label = link.querySelector('.load-more__label').getBoundingClientRect();
        var spinner = link.querySelector('.load-more__spinner').getBoundingClientRect();
        var button = link.getBoundingClientRect();
        return {
          offset: Math.abs((spinner.top + spinner.height / 2) - (label.top + label.height / 2)),
          escapesTop: button.top - label.top,
          escapesBottom: label.bottom - button.bottom
        };
      })();
    JS

    expect(geometry['offset']).to be_within(1).of(0)
    # Negative means the label is inside the button; a positive value is how far it hangs out.
    expect(geometry['escapesTop']).to be <= 1
    expect(geometry['escapesBottom']).to be <= 1
  end

  # The append has to fail without a real network failure: a 404 resource logs a
  # SEVERE console entry, and the suite-wide JavaScript guard fails the example on
  # one. Replacing the transport with a rejected promise exercises the handler's
  # failure branch and nothing else.
  scenario 'reports a failed request and keeps the button usable', :aggregate_failures do
    build_content_world(
      transcript_attributes: { title: 'Alpha transcript' },
      extra_transcripts: [{ title: 'Zulu transcript' }]
    )
    allow(Transcript).to receive(:home_page_size).and_return(1)
    home = HomePage.new.visit_path

    # A live region added at the same moment as its text is not announced, so the
    # region has to be in the document, and empty, before anything is written to it.
    # `text: ''` would match any content at all, so the emptiness is asserted directly.
    expect(page.find('.load-more__status', visible: :all).text).to eq('')

    page.execute_script('window.realAjax = $.ajax; $.ajax = function () { return $.Deferred().reject().promise(); };')
    home.load_more
    wait_for_ajax_settle

    expect(page.find('.load-more__status').text).to eq('Unable to load more, please try again.')
    expect(page.find('.load-more__label').text).to eq('Load more')
    expect(page).to have_no_css('.load-more.is-loading')
  end

  # The wrapper is re-rendered on success, so the message should disappear with it
  # rather than needing a second code path to clear it. Three transcripts and a page
  # size of one leave the control in place after the append, which is what makes the
  # cleared message observable rather than merely gone with the button.
  scenario 'clears the failure message when the next attempt succeeds', :aggregate_failures do
    build_content_world(
      transcript_attributes: { title: 'Alpha transcript' },
      extra_transcripts: [{ title: 'Mike transcript' }, { title: 'Zulu transcript' }]
    )
    allow(Transcript).to receive(:home_page_size).and_return(1)
    home = HomePage.new.visit_path

    page.execute_script('window.realAjax = $.ajax; $.ajax = function () { return $.Deferred().reject().promise(); };')
    home.load_more
    wait_for_ajax_settle
    expect(page.find('.load-more__status').text).to eq('Unable to load more, please try again.')

    page.execute_script('$.ajax = window.realAjax;')
    home.load_more
    wait_for_ajax_settle

    expect(page.find('.load-more__status', visible: :all).text).to eq('')
    expect(page.find('.load-more__label').text).to eq('Load more')
    expect(page).to have_css('.transcript_item__title', count: 2)
  end

  # Two clicks before the first response lands must not request page two twice,
  # which would append the same rows twice.
  scenario 'ignores a second click while the next page is loading', :aggregate_failures do
    build_content_world(
      transcript_attributes: { title: 'Alpha transcript' },
      extra_transcripts: [{ title: 'Zulu transcript' }]
    )
    allow(Transcript).to receive(:home_page_size).and_return(1)
    HomePage.new.visit_path

    page.execute_script("$('[data-load-more]').trigger('click'); $('[data-load-more]').trigger('click');")
    wait_for_ajax_settle

    expect(page).to have_css('.transcript_item__title', count: 2)
  end

  # An explicit `.html` must not survive into the data URL: the path's format
  # wins over the query parameter, so jQuery would receive HTML instead of JS.
  scenario 'does not carry an explicit html format into the Load more URL', :aggregate_failures, js: false do
    build_content_world(
      transcript_attributes: { title: 'Alpha transcript' },
      extra_transcripts: [{ title: 'Zulu transcript' }]
    )
    allow(Transcript).to receive(:home_page_size).and_return(1)

    visit '/home.html'

    expect(page.find('[data-load-more]')[:href]).not_to include('.html')
  end

  # Keyboard users must not lose their place when the focused button is replaced.
  scenario 'moves focus into the appended transcripts', :aggregate_failures do
    build_content_world(
      transcript_attributes: { title: 'Alpha transcript' },
      extra_transcripts: [{ title: 'Zulu transcript' }]
    )
    allow(Transcript).to receive(:home_page_size).and_return(1)
    HomePage.new.visit_path

    page.execute_script("document.querySelector('[data-load-more]').focus();")
    page.execute_script("document.querySelector('[data-load-more]').click();")

    expect(page).to have_css('.transcript_item__title', count: 2)
    expect(page.evaluate_script('document.activeElement.className')).to include('transcript_item')
  end

  # Without JavaScript the button is an ordinary link, so page two has to render
  # from the server rather than depend on the append script.
  scenario 'serves page two on the server for a visitor without JavaScript', :aggregate_failures, js: false do
    build_content_world(
      transcript_attributes: { title: 'Alpha transcript' },
      extra_transcripts: [{ title: 'Zulu transcript' }]
    )
    allow(Transcript).to receive_messages(home_page_size: 1, issued_home_page_seed?: true)

    visit root_path(page: 2, seed: 'abc')

    expect(page).to have_css('.transcript_item__title', count: 1)
    expect(page).to have_no_css('#load-more')
  end
  # rubocop:enable RSpec/ExampleLength

  private

  # The tag's `src` property, which the browser resolves to an absolute URL.
  def thumbnail_url
    page.evaluate_script("document.querySelector('img.transcript_item__image').src")
  end

  # Waits for the browser to finish the request for that exact URL. `loading="lazy"`
  # starts it after the element renders, and the log holds every image the page
  # fetched, so the entry is matched by URL rather than by a path fragment that any
  # other image would satisfy.
  def loaded_image_status(url)
    page.document.synchronize do
      status = page.evaluate_script(<<~JS, url)
        (function (url) {
          var entry = performance.getEntriesByType('resource').find(function (e) { return e.name === url; });
          return entry ? entry.responseStatus : null;
        })(arguments[0])
      JS
      raise Capybara::ElementNotFound, "the browser has not finished loading #{url}" if status.nil?

      status
    end
  end
end
