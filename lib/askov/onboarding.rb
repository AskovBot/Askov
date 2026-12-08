require_relative "openrouter"

module Askov
  # Onboarding: when the GitHub App is installed on a repository, Askov
  # reads the repository, asks OpenRouter for a project analysis, and
  # keeps that analysis as project context (in memory) for the commands
  # to use later.
  module Onboarding
    MAX_FILE_BYTES = 100_000
    MAX_TOTAL_BYTES = 1_000_000

    SKIP_DIRS = %w[
      .git node_modules vendor dist build .next coverage tmp __pycache__
      .venv venv target out .cache .turbo .serverless .terraform deps
      _build .dart_tool Pods DerivedData .gradle .idea .vscode
    ].freeze

    SKIP_FILES = %w[
      package-lock.json yarn.lock pnpm-lock.yaml poetry.lock Cargo.lock
      Gemfile.lock composer.lock
    ].freeze

    BINARY_EXTENSIONS = %w[
      png jpg jpeg gif webp ico bmp svg pdf zip tar gz bz2 xz 7z exe dll
      so dylib o a class jar war pyc pyo wasm woff woff2 ttf otf eot
      mp3 wav ogg mp4 mov avi mkv webm bin dat db sqlite sqlite3
      pickle pkl parquet idx pack
    ].freeze

    SYSTEM_PROMPT = "You are a senior software engineer. Analyze the project " \
      "from the source files below and write a concise overview: what the " \
      "project does, the main technologies, the structure, the entry points, " \
      "and any notable patterns. Keep it under 800 words."

    # In-memory project context, keyed by "owner/repo".
    class Store
      def initialize
        @data = {}
        @mutex = Mutex.new
      end

      def set(owner, repo, installation_id, analysis)
        @mutex.synchronize do
          @data["#{owner}/#{repo}"] = {
            owner: owner, repo: repo, installation_id: installation_id,
            analysis: analysis, stored_at: Time.now
          }
        end
      end

      def get(owner, repo)
        @mutex.synchronize { @data["#{owner}/#{repo}"] }
      end

      def clear
        @mutex.synchronize { @data.clear }
      end
    end

    STORE = Store.new

    def self.skip_path?(path)
      parts = path.split("/")
      return true if parts.any? { |part| SKIP_DIRS.include?(part) }
      return true if SKIP_FILES.include?(parts.last)
      return true if path.end_with?(".min.js", ".min.css")

      ext = File.extname(path).delete_prefix(".").downcase
      BINARY_EXTENSIONS.include?(ext)
    end

    # Read the repository tree: all text files, within the size limits.
    # Returns { files:, total_bytes:, skipped: }.
    def self.read_repository(client, owner, repo)
      repo_info = client.get_repo(owner, repo)
      branch = repo_info["default_branch"] || "main"
      tree = client.get_tree(owner, repo, branch, recursive: true)
      entries = tree["tree"] || []

      files = []
      total_bytes = 0
      skipped = 0
      entries.each do |entry|
        next unless entry["type"] == "blob"

        path = entry["path"]
        if skip_path?(path) || (entry["size"] || 0) > MAX_FILE_BYTES
          skipped += 1
          next
        end
        break if total_bytes >= MAX_TOTAL_BYTES

        file = client.get_file(owner, repo, path)
        next if file.nil?

        content = file[:content]
        unless content.valid_encoding? && !content.include?("\x00")
          skipped += 1
          next
        end

        content = "#{content[0, MAX_FILE_BYTES]}\n[... truncated ...]" if content.bytesize > MAX_FILE_BYTES
        total_bytes += content.bytesize
        files << { path: path, content: content }
      end

      { files: files, total_bytes: total_bytes, skipped: skipped }
    end

    def self.build_overview(owner, repo, read)
      parts = ["Repository: #{owner}/#{repo}", "Files read: #{read[:files].length} (#{read[:total_bytes]} bytes)"]
      read[:files].each do |file|
        parts << "=== #{file[:path]} ===\n#{file[:content]}"
      end
      parts.join("\n\n")
    end

    # Run the onboarding for one repository: read it, ask OpenRouter for
    # an analysis, store the analysis as project context. Returns the
    # analysis, or nil when onboarding is skipped (no API key) or fails.
    # `openrouter` is an OpenRouter::Client or nil; `logger` receives log
    # lines (defaults to $stdout).
    def self.run_installation(client:, owner:, repo:, installation_id:, openrouter: nil, logger: nil)
      log = logger || ->(line) { puts line }
      if openrouter.nil?
        log.call("[askov] Onboarding skipped for #{owner}/#{repo}: OPENROUTER_API_KEY is not set.")
        return nil
      end

      read = read_repository(client, owner, repo)
      log.call("[askov] Onboarding read for #{owner}/#{repo}: #{read[:files].length} files, " \
               "#{read[:total_bytes]} bytes (#{read[:skipped]} skipped).")
      overview = build_overview(owner, repo, read)
      analysis = openrouter.complete([
        { "role" => "system", "content" => SYSTEM_PROMPT },
        { "role" => "user", "content" => overview }
      ])
      STORE.set(owner, repo, installation_id, analysis)
      log.call("[askov] Onboarding analysis stored for #{owner}/#{repo} (installation #{installation_id}).")
      analysis
    rescue StandardError => e
      log.call("[askov] Onboarding failed for #{owner}/#{repo}: #{e.class}: #{e.message}")
      nil
    end
  end
end
