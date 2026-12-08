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

require_relative "test_helper"

class ScaffoldTest < Minitest::Test
  def test_node_api_files
    files = Askov::Scaffold.scaffold_files("node-api", "my-api")
    assert_equal %w[src/index.ts package.json tsconfig.json README.md], files.map { |f| f[:path] }
    package = files.find { |f| f[:path] == "package.json" }
    assert_includes package[:content], '"name":"my-api"'
    index = files.find { |f| f[:path] == "src/index.ts" }
    assert_includes index[:content], 'name: "my-api"'
    refute_includes files.map { |f| f[:content] }.join, "{{NAME}}"
  end

  def test_python_api_files
    files = Askov::Scaffold.scaffold_files("python-api", "my-py-api")
    assert_equal %w[main.py README.md], files.map { |f| f[:path] }
    assert_includes files[0][:content], 'NAME = "my-py-api"'
    refute_includes files.map { |f| f[:content] }.join, "{{NAME}}"
  end

  def test_static_site_files
    files = Askov::Scaffold.scaffold_files("static-site", "my-site")
    assert_equal %w[index.html styles.css README.md], files.map { |f| f[:path] }
    assert_includes files[0][:content], "<title>my-site</title>"
    refute_includes files.map { |f| f[:content] }.join, "{{NAME}}"
  end
end
