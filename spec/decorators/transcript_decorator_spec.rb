# frozen_string_literal: true
require 'rails_helper'

RSpec.describe TranscriptDecorator do
  describe '#homepage_description' do
    # The only Sanitize call site: disallowed markup, and its content, is removed
    # before the text is truncated. This is what makes a Sanitize major bump safe
    # to judge.
    it 'removes disallowed markup and keeps the text', :aggregate_failures do
      transcript = build_stubbed(:transcript, description: '<p>Hello <script>alert(1)</script>world</p>')

      description = transcript.decorate.homepage_description

      expect(description).to include('Hello', 'world')
      expect(description).not_to include('script', 'alert')
    end
  end
end
