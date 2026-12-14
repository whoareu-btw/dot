#!/usr/bin/env ruby
# frozen_string_literal: true

# projector-mirror: Windows "Win+P"-style projection menu for wlroots compositors.
# Pick a mode in rofi; sends a desktop notification when a projector starts/stops
# being used.
#
# Needs in PATH: ruby, wlr-randr, wl-mirror, rofi (Wayland-capable), libnotify.
# Ad-hoc with Nix:
#   nix-shell -p ruby wl-mirror wlr-randr rofi libnotify --run ./projector-mirror.rb
#
# Modes:
#   PC screen only      only the laptop panel stays on
#   Duplicate           wl-mirror shows the laptop screen fullscreen on the target
#   Extend              target becomes a second desktop next to the laptop panel
#   Second screen only  target on, laptop panel off
#
# Usage:
#   projector-mirror.rb                       # rofi menu
#   projector-mirror.rb -m extend             # skip the menu (good for keybindings)
#   projector-mirror.rb -m extend --side left # put the target left of the source
#   projector-mirror.rb -s eDP-1 -t HDMI-A-2  # choose outputs explicitly
#   projector-mirror.rb --stop                # only stop wl-mirror, keep layout

require "json"
require "open3"
require "optparse"

APP = "projector-mirror"
STATE = File.join(ENV.fetch("XDG_RUNTIME_DIR", "/tmp"), "projector-mirror.state")

ROFI_THEME = <<~'RASI'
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
      width:            48em;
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
      columns:          1;
      lines:            5;
      dynamic:          true;
      scrollbar:        false;
      padding:          2px;
      background-color: @retro-field;
      border:           2px 0px 0px 2px;
      border-color:     @retro-shadow;
      border-radius:    0px;
  }

  element {
      padding:       3px 6px;
      border:        1px;
      border-color:  transparent;
      border-radius: 0px;
  }

  element normal.normal, element alternate.normal,
  element normal.urgent, element alternate.urgent {
      background-color: @retro-field;
      text-color:       @retro-ink;
      border-color:     transparent;
      border-radius:    0px;
  }

  element normal.active, element alternate.active {
      background-color: @retro-face;
      text-color:       @retro-ink;
      border-color:     @retro-shadow;
      border-radius:    0px;
  }

  element selected.normal, element selected.active, element selected.urgent {
      background-color: @retro-navy;
      text-color:       @retro-title-fg;
      border-color:     @retro-dark;
      border-radius:    0px;
  }

  element-text {
      background-color: inherit;
      text-color:       inherit;
      border-radius:    0px;
  }
RASI

MODES = {
  pc: "PC screen only",
  duplicate: "Duplicate",
  extend: "Extend",
  second: "Second screen only"
}.freeze

SIDE_TEXT = { "right" => "right of", "left" => "left of", "above" => "above", "below" => "below" }.freeze

Output = Struct.new(:name, :description, :enabled, :width, :height, :scale, :transform,
                    keyword_init: true) do
  def internal?  = name.match?(/\A(eDP|LVDS|DSI)/i)
  def projector? = description.match?(/projector/i)

  # wlr-randr descriptions end with " (HDMI-A-2)"; drop that for display
  def pretty = description.sub(/\s*\(#{Regexp.escape(name)}\)\z/, "")

  # size in compositor (logical) pixels, accounting for rotation and scale
  def logical_size
    w = width || 1920
    h = height || 1080
    w, h = h, w if transform.to_s.match?(/90|270/)
    [(w / scale).round, (h / scale).round]
  end
end

# ---------------------------------------------------------------- helpers

def quiet?(*cmd) = system(*cmd, out: File::NULL, err: File::NULL)

def mirroring? = quiet?("pgrep", "-x", "wl-mirror")

def stop_mirror = quiet?("pkill", "-x", "wl-mirror")

def notify(title, body, urgency: "normal", icon: "video-display")
  quiet?("notify-send", "-a", APP, "-u", urgency, "-i", icon, title, body)
end

# The state file lets the background wl-mirror watcher know whether it is still
# "the current mode" when wl-mirror exits, so it stays quiet if you switched modes.
def set_state(value) = File.write(STATE, value)

def get_state
  File.read(STATE).strip
rescue SystemCallError
  nil
end

def fetch_outputs
  json, status = Open3.capture2("wlr-randr", "--json")
  abort "wlr-randr failed (is a wlroots-based compositor running?)" unless status.success?

  JSON.parse(json).map do |o|
    modes = o["modes"] || []
    mode  = modes.find { |m| m["current"] } || modes.find { |m| m["preferred"] } || modes.first
    desc  = o["description"] || [o["make"], o["model"]].compact.join(" ")

    Output.new(
      name: o.fetch("name"),
      description: desc.to_s,
      enabled: o["enabled"],
      width: mode && mode["width"],
      height: mode && mode["height"],
      scale: (o["scale"] || 1.0).to_f,
      transform: o["transform"] || "normal"
    )
  end
end

# Applies a wlr-randr configuration in one call (so the compositor never sees an
# intermediate state with no active output).
def randr(*args)
  out, status = Open3.capture2e("wlr-randr", *args)
  return true if status.success?

  notify("Display change failed", out.lines.first.to_s.strip,
         urgency: "critical", icon: "dialog-error")
  false
end

# Shows `labels` in rofi and returns the chosen index (nil if cancelled).
def rofi_pick(prompt, labels, mesg: nil, active: nil)
  cmd = ["rofi", "-dmenu", "-i", "-no-custom", "-format", "i", "-p", prompt,
         "-theme-str", ROFI_THEME]
  cmd += ["-mesg", mesg] if mesg
  cmd += ["-a", active.to_s] if active
  out, status = Open3.capture2(*cmd, stdin_data: labels.join("\n"))
  status.success? && !out.strip.empty? ? out.to_i : nil
end

def current_mode(src, tgt)
  return :duplicate if mirroring?
  return :pc unless tgt.enabled
  return :second unless src.enabled

  :extend
end

# Places `src` and `tgt` next to each other (both on). `side` is where `tgt` goes.
def layout_args(src, tgt, side)
  sw, sh = src.logical_size
  tw, th = tgt.logical_size
  src_pos, tgt_pos =
    case side
    when "left"  then [[tw, 0], [0, 0]]
    when "above" then [[0, th], [0, 0]]
    when "below" then [[0, 0], [0, sh]]
    else              [[0, 0], [sw, 0]]
    end

  ["--output", src.name, "--on", "--pos", src_pos.join(","),
   "--output", tgt.name, "--on", "--pos", tgt_pos.join(",")]
end

def announce(mode, src, tgt, side)
  label = MODES[mode]
  detail =
    case mode
    when :pc        then "#{src.name} only"
    when :duplicate then "#{src.name} → #{tgt.name}"
    when :extend    then "#{tgt.name} #{SIDE_TEXT[side]} #{src.name}"
    when :second    then "#{tgt.name} only"
    end

  if tgt.projector?
    if mode == :pc
      notify("Projector no longer in use", "#{label} — #{tgt.name} switched off")
    else
      notify("Projector in use", "#{label} — #{detail}\n#{tgt.pretty}")
    end
  else
    notify("Display mode: #{label}", detail)
  end
end

# ---------------------------------------------------------------- modes

def duplicate(src, tgt)
  set_state("switching") # silences the previous watcher, if any
  if mirroring?
    stop_mirror
    sleep 0.3
  end

  # both outputs on, apart from each other, then mirror fullscreen onto the target
  return unless randr(*layout_args(src, tgt, "right"))

  sleep 0.5

  # Detach so a keybinding / terminal returns immediately; this background process
  # stays around to watch wl-mirror and notify when it ends.
  Process.daemon(true, true)
  token = "duplicate:#{Process.pid}"
  set_state(token)

  pid = Process.spawn("wl-mirror", "--fullscreen-output", tgt.name, src.name,
                      %i[out err] => File::NULL)

  sleep 0.7
  if Process.wait2(pid, Process::WNOHANG)
    set_state("none")
    notify("Mirroring failed", "wl-mirror exited immediately (#{src.name} → #{tgt.name})",
           urgency: "critical", icon: "dialog-error")
    return
  end

  announce(:duplicate, src, tgt, "right")

  Process.wait(pid)
  sleep 1
  return unless get_state == token # another mode took over, nothing to report

  set_state("none")
  if tgt.projector?
    notify("Projector no longer in use", "Stopped mirroring to #{tgt.name}")
  else
    notify("Screen mirroring stopped", "Stopped mirroring to #{tgt.name}")
  end
end

def apply_mode(mode, src, tgt, others, side)
  if mode == :duplicate
    duplicate(src, tgt)
    return
  end

  set_state(mode.to_s)
  stop_mirror

  ok =
    case mode
    when :pc
      off = (others + [tgt]).flat_map { |o| ["--output", o.name, "--off"] }
      randr("--output", src.name, "--on", "--pos", "0,0", *off)
    when :extend
      randr(*layout_args(src, tgt, side))
    when :second
      off = (others + [src]).flat_map { |o| ["--output", o.name, "--off"] }
      randr("--output", tgt.name, "--on", "--pos", "0,0", *off)
    end

  announce(mode, src, tgt, side) if ok
end

# ---------------------------------------------------------------- main

opts = { side: "right" }
OptionParser.new do |o|
  o.banner = "Usage: #{File.basename($PROGRAM_NAME)} [options]"
  o.on("-m", "--mode MODE", %w[pc duplicate extend second stop],
       "pc | duplicate | extend | second | stop (skips the menu)") { |v| opts[:mode] = v.to_sym }
  o.on("-s", "--source OUTPUT", "laptop/primary output (default: internal panel)") { |v| opts[:source] = v }
  o.on("-t", "--target OUTPUT", "display to project to (default: ask if several)") { |v| opts[:target] = v }
  o.on("--side SIDE", %w[right left above below],
       "where the target goes for Extend (default: right)") { |v| opts[:side] = v }
  o.on("--stop", "only stop wl-mirror, leave the layout alone") { opts[:stop] = true }
end.parse!

if opts[:stop] || opts[:mode] == :stop
  stop_mirror
  exit
end

outputs  = fetch_outputs
src_name = opts[:source] || outputs.find(&:internal?)&.name

if src_name.nil? # no laptop panel (e.g. desktop): ask which output is "the PC screen"
  idx = rofi_pick("PC screen", outputs.map { |o| "#{o.name}  —  #{o.pretty}" }) or exit
  src_name = outputs[idx].name
end

src = outputs.find { |o| o.name == src_name } or abort "unknown output: #{src_name}"
targets = outputs.reject { |o| o.name == src.name }

if targets.empty?
  notify("No external display found", "Only #{src.name} is connected", icon: "dialog-information")
  exit
end

tgt =
  if opts[:target]
    targets.find { |o| o.name == opts[:target] } or abort "unknown target output: #{opts[:target]}"
  elsif targets.size == 1
    targets.first
  else
    labels = targets.map { |t| "#{'[projector]  ' if t.projector?}#{t.name}  —  #{t.pretty}" }
    idx = rofi_pick("Display", labels) or exit
    targets[idx]
  end

others = targets.reject { |o| o.name == tgt.name }
side   = opts[:side]
mode   = opts[:mode]

if mode.nil?
  now = current_mode(src, tgt)
  entries = [
    [:pc,        "PC screen only  —  #{src.name} only"],
    [:duplicate, "Duplicate  —  mirror #{src.name} fullscreen on #{tgt.name}"],
    [:extend,    "Extend  —  #{tgt.name} #{SIDE_TEXT[side]} #{src.name}"],
    [:second,    "Second screen only  —  #{tgt.name} only"]
  ]
  entries << [:stop, "Stop sharing  —  stop mirroring, keep the current layout"] if mirroring?
  active = entries.index { |m, _| m == now }
  mesg = "#{'Projector: ' if tgt.projector?}#{tgt.pretty} (#{tgt.name})  ·  now: #{MODES[now]}"

  idx = rofi_pick("Project", entries.map(&:last), mesg: mesg, active: active) or exit
  mode = entries[idx].first
end

if mode == :stop # the Duplicate watcher process sends the "no longer in use" notification
  stop_mirror
  exit
end

apply_mode(mode, src, tgt, others, side)
