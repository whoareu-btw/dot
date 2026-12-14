#!/usr/bin/env ruby
# frozen_string_literal: true

# labwc-keybinds.rb  (no gems needed, standard library only)
# Finds your labwc config (rc.xml) automatically and shows every keybind in it
# in a rofi popup styled like Windows 95 (gray window, navy selection).
#
# Needs rofi with Wayland support (rofi 2.0+ or the rofi-wayland package).
#
# Usage:
#   ruby labwc-keybinds.rb                    # rofi popup, Chicago95-style
#   ruby labwc-keybinds.rb --theme my.rasi    # use your own rofi theme instead
#   ruby labwc-keybinds.rb --text             # print a table in the terminal
#   ruby labwc-keybinds.rb --markdown         # print a markdown table
#   ruby labwc-keybinds.rb -o keybinds.md     # save the markdown table to a file
#   ruby labwc-keybinds.rb -c /path/rc.xml    # use a specific config file

require "optparse"

MODIFIERS = {
  "W" => "Super",
  "A" => "Alt",
  "C" => "Ctrl",
  "S" => "Shift"
}.freeze

ENTITIES = { "amp" => "&", "lt" => "<", "gt" => ">", "quot" => '"', "apos" => "'" }.freeze

# Matches the attributes inside a tag, even when a value contains ">" or "/".
ATTRS = %q{((?:[^>"']|"[^"]*"|'[^']*')*?)}

MAX_POPUP_LINES = 16

# Windows 95 look: #c0c0c0 gray window, soft white list, navy (#000080) selection.
# The list is only as tall as it needs to be, up to MAX_POPUP_LINES rows.
def chicago95_rofi_theme(row_count)
  lines = [row_count, MAX_POPUP_LINES].min
  scrollbar = row_count > MAX_POPUP_LINES

  <<~RASI
    * {
        retro-face:     #c0c0c0;
        retro-light:    #f4f4f0;
        retro-shadow:   #808080;
        retro-dark:     #000000;
        retro-navy:     #000080;
        retro-title-fg: #f2f2ee;
        retro-field:    #eeede8;
        retro-ink:      #000000;

        font:             "JetBrainsMono Nerd Font, JetBrains Mono 15";
        background-color: transparent;
        text-color:       @retro-ink;
        border:           0px;
        border-radius:    0px;
        margin:           0px;
        padding:          0px;
        spacing:          0px;
    }

    window {
        width:            760px;
        location:         center;
        anchor:           center;
        padding:          0px;
        background-color: @retro-face;
        border:           0px 2px 2px 0px;
        border-color:     @retro-dark;
        border-radius:    0px;
    }

    mainbox {
        children:         [ message, field-outer, list-outer ];
        spacing:          6px;
        padding:          4px;
        background-color: @retro-face;
        border:           2px 0px 0px 2px;
        border-color:     @retro-light;
        border-radius:    0px;
    }

    message {
        padding:          3px 5px;
        border:           0px;
        background-color: @retro-navy;
        text-color:       @retro-title-fg;
        border-radius:    0px;
    }

    textbox {
        text-color:     inherit;
        vertical-align: 0.5;
        border-radius:  0px;
    }

    field-outer {
        children:      [ inputbar ];
        expand:        false;
        border:        0px 2px 2px 0px;
        border-color:  @retro-light;
        border-radius: 0px;
    }

    inputbar {
        children:         [ prompt, entry ];
        spacing:          8px;
        padding:          4px 6px;
        background-color: @retro-field;
        border:           2px 0px 0px 2px;
        border-color:     @retro-shadow;
        border-radius:    0px;
    }

    prompt {
        text-color:    @retro-ink;
        border-radius: 0px;
    }

    entry {
        text-color:    @retro-ink;
        border-radius: 0px;
    }

    list-outer {
        children:      [ listview ];
        border:        0px 2px 2px 0px;
        border-color:  @retro-light;
        border-radius: 0px;
    }

    listview {
        lines:            #{lines};
        scrollbar:        #{scrollbar};
        spacing:          0px;
        padding:          2px;
        background-color: @retro-field;
        border:           2px 0px 0px 2px;
        border-color:     @retro-shadow;
        border-radius:    0px;
    }

    scrollbar {
        background-color: @retro-face;
        handle-color:     @retro-shadow;
        border:           0px 0px 0px 1px;
        border-color:     @retro-shadow;
        border-radius:    0px;
    }

    element {
        padding:       3px 4px;
        border:        1px;
        border-color:  transparent;
        border-radius: 0px;
    }

    element normal.normal, element alternate.normal,
    element normal.active, element alternate.active,
    element normal.urgent, element alternate.urgent {
        background-color: @retro-field;
        text-color:       @retro-ink;
        border-color:     transparent;
        border-radius:    0px;
    }

    element selected.normal, element selected.active, element selected.urgent {
        background-color: @retro-navy;
        text-color:       @retro-title-fg;
        border-color:     @retro-dark;
        border-radius:    0px;
    }

    element-text {
        padding:          0px 4px;
        background-color: inherit;
        text-color:       inherit;
        border-radius:    0px;
    }
  RASI
end

# ---------------------------------------------------------------- config ---

# Where labwc looks for rc.xml, in order of priority.
def config_candidates
  user_dir = ENV.fetch("XDG_CONFIG_HOME", File.join(Dir.home, ".config"))
  system_dirs = ENV.fetch("XDG_CONFIG_DIRS", "/etc/xdg").split(":")
  [user_dir, *system_dirs].map { |dir| File.join(dir, "labwc", "rc.xml") }
end

def find_config(explicit_path)
  return explicit_path if explicit_path

  config_candidates.find { |path| File.readable?(path) } ||
    abort("Could not find rc.xml. Looked in:\n  #{config_candidates.join("\n  ")}\n" \
          "Pass your own path with: -c /path/to/rc.xml")
end

def unescape(text)
  text.gsub(/&(amp|lt|gt|quot|apos);/) { ENTITIES[Regexp.last_match(1)] }
end

# 'name="Execute" command="foot"' -> { "name" => "Execute", "command" => "foot" }
def parse_attrs(text)
  text.scan(/([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/).to_h do |name, dq, sq|
    [name, unescape(dq || sq)]
  end
end

# "W-S-Return" -> "Super + Shift + Return"
def pretty_key(key)
  *mods, name = key.split("-")
  (mods.map { |m| MODIFIERS.fetch(m, m) } + [name]).join(" + ")
end

# Turns the inside of a <keybind> into a list like ["Execute: foot", "Close"].
# Handles both  <action name="Execute" command="foot"/>
# and           <action name="Execute"><command>foot</command></action>
def read_actions(body)
  actions = []
  body.scan(%r{<action\b#{ATTRS}/?>|<command>(.*?)</command>}m) do |attrs, command|
    if attrs
      attrs = parse_attrs(attrs)
      actions << [attrs.delete("name").to_s, attrs.values]
    elsif actions.any?
      actions.last[1] << unescape(command.strip)
    end
  end
  actions.map do |name, details|
    details = details.reject(&:empty?)
    details.empty? ? name : "#{name}: #{details.join(' ')}"
  end
end

def read_keybinds(path)
  xml = File.read(path).gsub(/<!--.*?-->/m, "")
  keyboard = xml[%r{<keyboard\b.*?</keyboard>}m].to_s
  uses_defaults = keyboard.match?(%r{<default\s*/?>})

  rows = keyboard.scan(%r{<keybind\b#{ATTRS}(?:/>|>(.*?)</keybind>)}m).map do |attrs, body|
    key = parse_attrs(attrs)["key"].to_s
    actions = read_actions(body.to_s)
    [pretty_key(key), actions.empty? ? "(no action - key is unbound)" : actions.join("; ")]
  end
  [rows, uses_defaults]
end

# ---------------------------------------------------------------- output ---

def text_table(rows)
  width = rows.map { |key, _| key.length }.max
  rows.map { |key, action| "#{key.ljust(width)}  #{action}" }.join("\n")
end

def markdown_table(rows)
  lines = ["| Keybind | Action |", "|---|---|"]
  rows.each { |key, action| lines << "| `#{key}` | #{action.gsub('|', '\|')} |" }
  lines.join("\n")
end

DEFAULTS_NOTE = "Your config has <default />, so labwc's built-in default keybinds " \
                "are active too (see: man labwc-config)."

# ----------------------------------------------------------------- popup ---

def which(cmd)
  ENV.fetch("PATH", "").split(File::PATH_SEPARATOR)
     .map { |dir| File.join(dir, cmd) }
     .find { |path| File.file?(path) && File.executable?(path) }
end

# Why a popup can't be shown right now, or nil if it can.
def popup_problem
  return "rofi is not installed" unless which("rofi")

  if ENV["WAYLAND_DISPLAY"].to_s.empty? && ENV["DISPLAY"].to_s.empty?
    return "no graphical session found (WAYLAND_DISPLAY and DISPLAY are not set)"
  end

  nil
end

# rofi's message line understands markup, so "<default />" must be escaped.
def pango_escape(text)
  text.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
end

def show_popup(rows, theme, uses_defaults)
  width = rows.map { |key, _| key.length }.max
  lines = rows.map { |key, action| "#{key.ljust(width)}   #{action}" }

  # Shown as the navy title bar, e.g. "labwc keybinds  (7 keybinds + labwc defaults)"
  title = "labwc keybinds  (#{rows.size} keybinds#{' + labwc defaults' if uses_defaults})"

  cmd = ["rofi", "-dmenu", "-i", "-no-custom", "-p", "Find:", "-mesg", pango_escape(title)]
  cmd += theme ? ["-theme", theme] : ["-theme-str", chicago95_rofi_theme(rows.size)]

  # rofi prints the entry you pick; we only want to look at the list, so ignore it.
  IO.popen(cmd, "r+") do |io|
    io.write(lines.join("\n"))
    io.close_write
    io.read
  end
end

# ------------------------------------------------------------------ main ---

options = {}
OptionParser.new do |o|
  o.banner = "Usage: labwc-keybinds.rb [options]"
  o.on("-c", "--config PATH", "Path to rc.xml (default: auto-detect)") { |v| options[:config] = v }
  o.on("-t", "--text", "Print a table in the terminal instead of a popup") { options[:text] = true }
  o.on("-m", "--markdown", "Print a markdown table") { options[:markdown] = true }
  o.on("-o", "--output FILE", "Save a markdown table to FILE") { |v| options[:output] = v }
  o.on("--theme NAME_OR_FILE", "Use this rofi theme instead of the built-in one") { |v| options[:theme] = v }
end.parse!

path = find_config(options[:config])
rows, uses_defaults = read_keybinds(path)
rows.sort_by!(&:first)

abort "No <keybind> entries found in #{path}." if rows.empty? && !uses_defaults

text_mode = options[:text] || options[:markdown] || options[:output]

unless text_mode
  problem = popup_problem
  unless problem
    show_popup(rows, options[:theme], uses_defaults)
    exit
  end

  warn "Can't open the popup: #{problem}. Printing the list here instead.\n\n"
end

output = options[:markdown] || options[:output] ? markdown_table(rows) : text_table(rows)

if options[:output]
  File.write(options[:output], output + "\n")
  puts "Saved #{rows.size} keybinds to #{options[:output]}"
else
  puts "Config: #{path}", ""
  puts output
end

puts "\nNote: #{DEFAULTS_NOTE}" if uses_defaults
