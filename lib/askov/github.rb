# Askov, a Github Bot
# Copyright (C) 2026 AskovBot
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program. If not, see <https://www.gnu.org/licenses/>.

require "base64"
require "json"
require "net/http"
require "uri"

module Askov
  class GitHubError < StandardError; end

  # Minimal HTTP transport over Net::HTTP. Returns [status, body_string].
  # A transport is any callable (method, url, headers, body) returning
  # the same shape; tests pass a fake one.
  module Http
    def self.request(method, url, headers, body = nil)
      uri = URI.parse(url)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = 30
      http.read_timeout = 30
      request = case method
                when "GET" then Net::HTTP::Get.new(uri)
                when "POST" then Net::HTTP::Post.new(uri)
                when "PATCH" then Net::HTTP::Patch.new(uri)
                when "PUT" then Net::HTTP::Put.new(uri)
                when "DELETE" then Net::HTTP::Delete.new(uri)
                else raise ArgumentError, "unsupported HTTP method #{method}"
                end
      headers.each { |key, value| request[key] = value }
      request.body = body unless body.nil?
      response = http.request(request)
      [response.code.to_i, response.body.to_s]
    end
  end

  class GitHubClient
    def initialize(token: nil, get_token: nil, base_url: "https://api.github.com", transport: nil)
      raise ArgumentError, "GitHubClient needs a token or a get_token provider." if token.nil? && get_token.nil?

      @token = token
      @get_token = get_token
      @base_url = base_url
      @transport = transport || Http.method(:request)
    end

    def resolve_token
      @get_token ? @get_token.call : @token
    end

    def request(path, method, body = nil)
      headers = {
        "Accept" => "application/vnd.github+json",
        "Authorization" => "Bearer #{resolve_token}",
        "Content-Type" => "application/json",
        "User-Agent" => "askov",
        "X-GitHub-Api-Version" => "2022-11-28"
      }
      payload = body.nil? ? nil : JSON.generate(body)
      status, text = @transport.call(method, "#{@base_url}#{path}", headers, payload)
      data = text.nil? || text.empty? ? nil : JSON.parse(text)
      [status, data]
    end

    def request_or_throw(path, method, body = nil)
      status, data = request(path, method, body)
      unless status >= 200 && status < 300
        message = data.is_a?(Hash) && data["message"].is_a?(String) ? data["message"] : "GitHub API error #{status}"
        raise GitHubError, "GitHub API #{method} #{path} failed (#{status}): #{message}"
      end
      data
    end

    def get_issue(owner, repo, issue_number)
      request_or_throw("/repos/#{owner}/#{repo}/issues/#{issue_number}", "GET")
    end

    def get_repo(owner, repo)
      request_or_throw("/repos/#{owner}/#{repo}", "GET")
    end

    def get_tree(owner, repo, sha, recursive: true)
      suffix = recursive ? "?recursive=1" : ""
      request_or_throw("/repos/#{owner}/#{repo}/git/trees/#{sha}#{suffix}", "GET")
    end

    def list_comments(owner, repo, issue_number)
      request_or_throw("/repos/#{owner}/#{repo}/issues/#{issue_number}/comments?per_page=100", "GET")
    end

    def create_comment(owner, repo, issue_number, body)
      request_or_throw("/repos/#{owner}/#{repo}/issues/#{issue_number}/comments", "POST", { "body" => body })
    end

    def add_labels(owner, repo, issue_number, labels)
      request_or_throw("/repos/#{owner}/#{repo}/issues/#{issue_number}/labels", "POST", { "labels" => labels })
    end

    def close_issue(owner, repo, issue_number)
      request_or_throw("/repos/#{owner}/#{repo}/issues/#{issue_number}", "PATCH", { "state" => "closed" })
    end

    # Read a file from a repository. Returns nil when the file does
    # not exist. The content is returned decoded from base64.
    def get_file(owner, repo, path)
      encoded = path.split("/").map { |part| URI.encode_www_form_component(part) }.join("/")
      status, data = request("/repos/#{owner}/#{repo}/contents/#{encoded}", "GET")
      return nil if status == 404

      unless status >= 200 && status < 300
        message = data.is_a?(Hash) && data["message"].is_a?(String) ? data["message"] : "GitHub API error #{status}"
        raise GitHubError, "GitHub API GET contents failed (#{status}): #{message}"
      end
      raise GitHubError, "GitHub path #{path} is not a file" unless data.is_a?(Hash) && data["type"] == "file" && data["content"].is_a?(String)

      { content: Base64.decode64(data["content"].delete("\n")), sha: data["sha"] || "" }
    end

    # Create a file in a repository. Raises when the file already exists
    # (use get_file first when that matters).
    def create_file(owner, repo, path, content, message)
      encoded = path.split("/").map { |part| URI.encode_www_form_component(part) }.join("/")
      request_or_throw(
        "/repos/#{owner}/#{repo}/contents/#{encoded}", "PUT",
        { "message" => message, "content" => Base64.strict_encode64(content) }
      )
    end
  end
end
