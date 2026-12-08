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

require_relative "askov/version"
require_relative "askov/config"
require_relative "askov/github"
require_relative "askov/github_app"
require_relative "askov/openrouter"
require_relative "askov/onboarding"
require_relative "askov/scaffold"
require_relative "askov/commands"
require_relative "askov/server"

module Askov
  # Root namespace for the Askov GitHub automation bot.
  # Entry point: bin/askov
end
