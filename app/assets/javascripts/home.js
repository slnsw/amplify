// Place all the behaviors and hooks related to the matching controller here.
// All this logic will automatically be available in application.js.
$(document).ready(function() {
  $(document).mouseup(function(e) {
    var container = $("#data_theme_");
    var container2 = $("#data_collection_id_");
    var handler = $("#theme-filter:not('.open')");
    var handler2 = $("#collection-filter:not('.open')");

    if (!container.is(e.target) && container.has(e.target).length === 0) {
      $("#theme-filter").removeClass('open');
      container.hide();
    }

    if (!container2.is(e.target) && container2.has(e.target).length === 0) {
      $("#collection-filter").removeClass('open');
      container2.hide();
    }

    if (handler.is(e.target) || handler.has(e.target).length > 0) {
      handler.addClass('open');
      container.show();
    }

    if (handler2.is(e.target) || handler2.has(e.target).length > 0) {
      handler2.addClass('open');
      container2.show();
    }
  });

  $(".home-form").submit(function(event){
    $(this).find(":input").filter(function(){ return !this.value; }).attr("disabled", "disabled");
    $("#transcript-results").html('<div class="lds-ripple"><div></div><div></div></div>');
  })

  function setSelect2() {
    $("select:not([multiple=multiple])").select2({
      theme: "amplify",
      minimumResultsForSearch: Infinity
    });
  }

  function scrollDown() {
    var results = document.querySelector('#transcript-results');
    if (results) {
      setTimeout(function () {
        results.scrollIntoView({
          block: 'start',
          inline: 'start',
          behavior: 'smooth',
        });
      }, 0);
    }
  }

  setSelect2();
  window.legacyThumbnails();
  if (window.location.search.length > 0) {
    scrollDown();
  }

  // Append the next page instead of replacing the list. The href is a real URL,
  // so it still works when this script does not run.
  $(document).on('click', '[data-load-more]', function(event) {
    // A modified click, or a button other than the left one, means "open this
    // somewhere else": leave the real href to the browser instead of cancelling it.
    // `button` is absent on a click triggered in code, so this only guards real ones.
    if (event.button > 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) {
      return;
    }
    event.preventDefault();
    var $link = $(this);
    if ($link.data('loading')) return;

    var $wrapper = $link.closest('.load-more');
    var $label = $link.find('.load-more__label');
    // The idle wording lives in the template, so it is captured rather than repeated.
    $label.data('idle', $label.data('idle') || $label.text());

    $link.data('loading', true);
    $wrapper.addClass('is-loading').attr('aria-busy', 'true');
    $wrapper.find('.load-more__status').text('');
    $label.text('Loading..');

    $.ajax({ url: $link.data('url'), dataType: 'script' })
      .fail(function() {
        $link.data('loading', false);
        $wrapper.removeClass('is-loading').removeAttr('aria-busy');
        $label.text($label.data('idle'));
        $wrapper.find('.load-more__status').text('Unable to load more, please try again.');
      });
  });

  $('#institution').change(function() {
    $(this.form).submit();
  });
})
