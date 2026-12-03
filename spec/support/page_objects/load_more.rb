# frozen_string_literal: true

# The "Load more" control on the public listings. The home and institution pages
# render the same partial, so the selector and the interaction live here rather
# than being copied into each page object.
module LoadMore
  LOAD_MORE = '[data-load-more]'

  def load_more
    page.find(LOAD_MORE).click
    self
  end

  def has_load_more?
    page.has_css?(LOAD_MORE)
  end

  def has_no_load_more?
    page.has_no_css?(LOAD_MORE)
  end
end
