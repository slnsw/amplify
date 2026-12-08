# frozen_string_literal: true

require 'rails_helper'

RSpec.describe HomeController, type: :controller do
  describe '#index' do
    subject { get :index }

    let(:params) { { q: 'test' } }
    let(:transcripts) { [build_stubbed(:transcript)] }
    let(:user) { build_stubbed(:user) }

    before do
      allow(controller).to receive(:build_params).and_return(params)
      allow(TranscriptService).to receive(:home_page_listing).and_return(items: transcripts, more: false)
      allow(Theme).to receive(:order).with(name: :asc).and_return([])
      allow(SortList).to receive(:list).and_return([])
    end

    context 'when current_user is present' do
      before do
        allow(controller).to receive(:current_user).and_return(user)
        get :index
      end

      it 'responds with HTML content type' do
        expect(response.content_type).to include 'text/html'
      end

      it 'assigns `@build_params` with correct params' do
        expect(assigns(:build_params)).to include(params)
      end

      it 'assigns `@transcripts` from the TranscriptService' do
        expect(assigns(:transcripts)).to eq(transcripts)
      end

      it 'sets layout to `application_v2`' do
        expect(response).to render_template(layout: 'application_v2')
      end
    end

    context 'when current_user is nil' do
      before do
        allow(controller).to receive(:current_user).and_return(nil)
        get :index
      end

      it 'responds with HTML content type' do
        expect(response.content_type).to include 'text/html'
      end

      it 'assigns `@build_params` with correct params' do
        expect(assigns(:build_params)).to include(params)
      end

      it 'assigns `@transcripts` from the TranscriptService' do
        expect(assigns(:transcripts)).to eq(transcripts)
      end

      it 'sets layout to `application_v2`' do
        expect(controller.class._layout).to eq 'application_v2'
      end
    end
  end

  describe '#index with a page and seed' do
    let(:params) { {} }
    let(:generated_seed) { 'a' * 40 }
    let(:given_seed) { 'b' * 40 }

    before do
      allow(controller).to receive_messages(build_params: params, current_user: nil)
      allow(Theme).to receive(:order).with(name: :asc).and_return([])
      allow(SortList).to receive(:list).and_return([])
      allow(Transcript).to receive(:home_page_seed).and_return(generated_seed)
      allow(Transcript).to receive(:issued_home_page_seed?) { |seed| seed == given_seed }
      allow(TranscriptService).to receive(:home_page_listing).and_return(items: [], more: false)
    end

    it 'passes them through to the listing' do
      get :index, params: { page: 2, seed: given_seed }

      expect(TranscriptService).to have_received(:home_page_listing)
        .with(hash_including(page: 2, seed: given_seed))
    end

    it 'restarts from page one when the continuation seed has expired', :aggregate_failures do
      allow(Transcript).to receive(:issued_home_page_seed?).and_return(false)

      get :index, params: { page: 2, seed: 'c' * 40 }

      expect(assigns(:continuation_expired)).to be(true)
      expect(TranscriptService).to have_received(:home_page_listing)
        .with(hash_including(page: 1, seed: generated_seed))
    end

    it 'rejects a seed it never issued' do
      allow(Transcript).to receive(:issued_home_page_seed?).and_return(false)

      get :index, params: { page: 1, seed: 'c' * 40 }

      expect(TranscriptService).to have_received(:home_page_listing)
        .with(hash_including(seed: generated_seed))
    end

    it 'replaces a seed it did not generate' do
      get :index, params: { page: 1, seed: 'not-a-seed' }

      expect(TranscriptService).to have_received(:home_page_listing)
        .with(hash_including(seed: generated_seed))
    end

    it 'answers a js request' do
      get :index, params: { page: 2, seed: given_seed, format: :js }

      expect(response).to be_successful
    end
  end

  describe '#index with rendered views (hero content url=nil guard)' do
    render_views

    before do
      allow(controller).to receive(:build_params).and_return({})
      allow(TranscriptService).to receive(:home_page_listing).and_return(items: [], more: false)
      allow(Theme).to receive(:order).with(name: :asc).and_return([])
      allow(SortList).to receive(:list).and_return([])
    end

    it 'renders without NameError when institution is nil (url not defined)' do
      # home/index renders _hero_content with institution: nil — url must be initialized
      expect { get :index }.not_to raise_error
      expect(response).to have_http_status(:ok)
    end
  end
end
