module Askov
  module Scaffold
    TEMPLATES_DIR = File.expand_path("templates", __dir__).freeze

    def self.render_template(file, name)
      template = File.read(File.join(TEMPLATES_DIR, file))
      template.gsub("{{NAME}}", name)
    end

    # Generate the files for a scaffold type. `name` is the project name
    # used inside the generated package.json, README and HTML title.
    # No file is written to disk here; the caller decides where they go.
    def self.scaffold_files(type, name)
      case type
      when "node-api"
        [
          { path: "src/index.ts", content: render_template("api-index.ts.tpl", name) },
          { path: "package.json", content: render_template("api-package.json.tpl", name) },
          { path: "tsconfig.json", content: render_template("api-tsconfig.json.tpl", name) },
          { path: "README.md", content: render_template("api-readme.md.tpl", name) }
        ]
      when "python-api"
        [
          { path: "main.py", content: render_template("py-api-main.py.tpl", name) },
          { path: "README.md", content: render_template("py-api-readme.md.tpl", name) }
        ]
      else
        [
          { path: "index.html", content: render_template("site-index.html.tpl", name) },
          { path: "styles.css", content: render_template("site-styles.css.tpl", name) },
          { path: "README.md", content: render_template("site-readme.md.tpl", name) }
        ]
      end
    end
  end
end
