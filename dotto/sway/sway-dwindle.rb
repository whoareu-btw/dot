#!/usr/bin/env ruby
# frozen_string_literal: true

# sway-dwindle.rb: Hyprland-style "dwindle" auto-tiling for Sway.
#
# Whenever focus changes or a window opens, closes or moves, the script looks
# at the focused window and sets its split direction from its shape:
#
#   wider than tall  -> splith  (the next window opens to the right)
#   taller than wide -> splitv  (the next window opens below)
#
# So every new window halves the space of the window you were on, which is
# the same pattern as Hyprland's dwindle layout.
#
# Needs only Ruby's standard library, no gems.
#
# Setup (~/.config/sway/config):
#   exec_always ~/.config/sway/sway-dwindle.rb
#   exec_always ~/.config/sway/sway-dwindle.rb --ratio 1.2 --workspaces 1,2,3
#
# Options:
#   --ratio R          split horizontally only if width > height * R (default 1.0)
#   --workspaces LIST  comma-separated workspace names to act on (default: all)
#   --debug            log what the script does to stderr
#
# Floating windows, fullscreen windows and tabbed/stacked containers are left
# alone, so you can still arrange those by hand.

require "socket"
require "json"
require "optparse"
require "tmpdir"

# Minimal client for the i3/Sway IPC protocol.
module SwayIPC
  MAGIC       = "i3-ipc".b
  HEADER_SIZE = 14 # magic (6) + payload length (4) + message type (4)

  RUN_COMMAND = 0
  SUBSCRIBE   = 2
  GET_TREE    = 4

  EVENT_WINDOW = 0x8000_0000 | 3

  class Connection
    def initialize(path)
      @sock = UNIXSocket.new(path)
    end

    # Send a message and return the parsed reply (nil if the socket closed).
    def request(type, payload = "")
      send_message(type, payload)
      msg = read_message
      msg && msg.last
    end

    def send_message(type, payload = "")
      payload = payload.b
      @sock.write(MAGIC + [payload.bytesize, type].pack("LL") + payload)
    end

    # Returns [type, parsed_json], or nil when Sway closes the connection.
    def read_message
      header = @sock.read(HEADER_SIZE)
      return nil if header.nil? || header.bytesize < HEADER_SIZE
      raise "unexpected IPC header" unless header[0, 6] == MAGIC

      length, type = header[6, 8].unpack("LL")
      body = length.zero? ? "{}" : @sock.read(length)
      return nil if body.nil?

      [type, JSON.parse(body.force_encoding(Encoding::UTF_8))]
    end
  end
end

class Dwindle
  # Window events that can change which container is focused or how big it is.
  HANDLED_EVENTS = %w[new close move focus floating fullscreen_mode].freeze
  SPLIT_LAYOUTS  = %w[splith splitv].freeze

  def initialize(socket_path, ratio:, workspaces:, debug:)
    @events     = SwayIPC::Connection.new(socket_path) # subscription only
    @commands   = SwayIPC::Connection.new(socket_path) # queries and commands
    @ratio      = ratio
    @workspaces = workspaces
    @debug      = debug
  end

  def run
    reply = @events.request(SwayIPC::SUBSCRIBE, JSON.generate(["window"]))
    abort "sway-dwindle: could not subscribe to window events" unless reply && reply["success"]

    adjust_split # handle whatever is focused right now

    while (msg = @events.read_message)
      type, event = msg
      next unless type == SwayIPC::EVENT_WINDOW
      next unless HANDLED_EVENTS.include?(event["change"])

      adjust_split
    end
  end

  private

  def log(message)
    warn "sway-dwindle: #{message}" if @debug
  end

  def adjust_split
    tree = @commands.request(SwayIPC::GET_TREE)
    return unless tree

    path = focused_path(tree)
    return if path.nil? || path.size < 2

    node   = path[-1]
    parent = path[-2]

    # Only tiled, non-fullscreen windows inside a normal split container.
    return unless node["type"] == "con"
    return unless node["fullscreen_mode"].to_i.zero?
    return unless SPLIT_LAYOUTS.include?(parent["layout"])

    workspace = path.find { |n| n["type"] == "workspace" }
    return if @workspaces && !(workspace && @workspaces.include?(workspace["name"]))

    rect   = node["rect"]
    wanted = rect["width"] > rect["height"] * @ratio ? "splith" : "splitv"
    return if parent["layout"] == wanted # already right, avoids needless nesting

    log "con #{node["id"]} is #{rect["width"]}x#{rect["height"]}, setting #{wanted}"
    @commands.request(SwayIPC::RUN_COMMAND, "[con_id=#{node["id"]}] #{wanted}")
  rescue JSON::ParserError, KeyError, TypeError => e
    log "skipped event: #{e.class}: #{e.message}"
  end

  # Path of nodes from the tree root down to the focused node.
  def focused_path(node, path = [])
    path += [node]
    return path if node["focused"]

    (node["nodes"] + node["floating_nodes"]).each do |child|
      found = focused_path(child, path)
      return found if found
    end
    nil
  end
end

options = { ratio: 1.0, workspaces: nil, debug: false }

OptionParser.new do |o|
  o.banner = "Usage: sway-dwindle.rb [options]"
  o.on("--ratio R", Float, "split horizontally if width > height * R (default 1.0)") { |v| options[:ratio] = v }
  o.on("--workspaces LIST", "comma-separated workspace names (default: all)") do |v|
    options[:workspaces] = v.split(",").map(&:strip)
  end
  o.on("--debug", "log actions to stderr") { options[:debug] = true }
  o.on("-h", "--help", "show this help") do
    puts o
    exit
  end
end.parse!

socket_path = ENV["SWAYSOCK"] || ENV["I3SOCK"]
abort "sway-dwindle: SWAYSOCK is not set (are you running under Sway?)" unless socket_path

# One instance per Sway session, so `exec_always` on config reload doesn't stack copies.
lock_dir = ENV["XDG_RUNTIME_DIR"] || Dir.tmpdir
$lock_file = File.open(File.join(lock_dir, "sway-dwindle-#{File.basename(socket_path)}.lock"),
                       File::RDWR | File::CREAT, 0o600)
exit 0 unless $lock_file.flock(File::LOCK_EX | File::LOCK_NB)

trap("INT")  { exit }
trap("TERM") { exit }

begin
  Dwindle.new(socket_path, **options).run
rescue Errno::EPIPE, Errno::ECONNRESET, EOFError
  # Sway went away; nothing left to do.
end
