require_relative "test_helper"
require "json"

class OpenRouterTest < Minitest::Test
  def test_complete_posts_to_openrouter_and_returns_content
    calls = []
    transport = lambda do |method, url, headers, body|
      calls << { method: method, url: url, headers: headers, body: JSON.parse(body) }
      [200, JSON.generate({ "choices" => [{ "message" => { "content" => "A small API project." } }] })]
    end
    client = Askov::OpenRouter::Client.new(api_key: "sk-test", model: "openai/gpt-4o-mini", transport: transport)
    result = client.complete([{ "role" => "user", "content" => "Analyze this." }])
    assert_equal "A small API project.", result
    assert_equal 1, calls.length
    assert_equal "POST", calls[0][:method]
    assert_equal "https://openrouter.ai/api/v1/chat/completions", calls[0][:url]
    assert_equal "Bearer sk-test", calls[0][:headers]["Authorization"]
    assert_equal "openai/gpt-4o-mini", calls[0][:body]["model"]
    assert_equal [{ "role" => "user", "content" => "Analyze this." }], calls[0][:body]["messages"]
  end

  def test_default_model
    transport = lambda do |_method, _url, _headers, body|
      [200, JSON.generate({ "choices" => [{ "message" => { "content" => "ok" } }] })]
    end
    calls = []
    recording = lambda do |method, url, headers, body|
      calls << JSON.parse(body)["model"]
      transport.call(method, url, headers, body)
    end
    client = Askov::OpenRouter::Client.new(api_key: "sk-test", transport: recording)
    client.complete([{ "role" => "user", "content" => "hi" }])
    assert_equal ["openai/gpt-4o-mini"], calls
  end

  def test_raises_without_api_key
    assert_raises(ArgumentError) { Askov::OpenRouter::Client.new(api_key: "") }
    assert_raises(ArgumentError) { Askov::OpenRouter::Client.new(api_key: nil) }
  end

  def test_raises_on_api_error_with_message
    transport = lambda do |_method, _url, _headers, _body|
      [401, JSON.generate({ "error" => { "message" => "No auth credentials found" } })]
    end
    client = Askov::OpenRouter::Client.new(api_key: "bad", transport: transport)
    error = assert_raises(Askov::OpenRouterError) { client.complete([{ "role" => "user", "content" => "hi" }]) }
    assert_match(/No auth credentials found/, error.message)
  end

  def test_raises_on_empty_completion
    transport = lambda do |_method, _url, _headers, _body|
      [200, JSON.generate({ "choices" => [] })]
    end
    client = Askov::OpenRouter::Client.new(api_key: "sk-test", transport: transport)
    assert_raises(Askov::OpenRouterError) { client.complete([{ "role" => "user", "content" => "hi" }]) }
  end
end
