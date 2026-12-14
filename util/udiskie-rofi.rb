#!/usr/bin/env ruby
# frozen_string_literal: true

# udiskie-rofi: mount, unmount and power off removable drives from rofi,
# using udiskie's command line tools instead of the tray icon.
#
# Needs: ruby, rofi, lsblk + findmnt (util-linux), udiskie, udisks2.
# Optional: notify-send (libnotify) for desktop notifications.
#
# Custom rofi theme/options: export UDISKIE_ROFI_ARGS='-theme ~/.config/rofi/foo.rasi'

require 'json'
require 'open3'
require 'shellwords'
require 'tempfile'

USAGE = <<~TEXT
  Usage: udiskie-rofi [--all] [mount|unmount|poweroff]

    (no action)   choose an action in rofi, then a device
    mount         list drives/partitions that can be mounted
    unmount       list mounted partitions
    poweroff      list drives; unmounts everything on it, then powers it off
    --all         also include non-removable disks (system mounts stay hidden)
TEXT

REQUIRED   = %w[rofi lsblk findmnt udiskie-mount udiskie-umount udisksctl].freeze
IGNORED_FS = %w[swap LVM2_member linux_raid_member].freeze
SYSTEM_MOUNT = %r{\A(/|/boot.*|/efi|/home|/usr|/var|/nix.*|\[SWAP\])\z}
ACTIONS = { 'mount' => 'Mount', 'unmount' => 'Unmount', 'poweroff' => 'Power off' }.freeze

# Windows 95 / Chicago95 look matching wallpicker.py. Window width and line
# count are set on every run in rofi_pick, so the menu stays compact.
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
      location:         center;
      anchor:           center;
      width:            30ch;
      padding:          0px;
      background-color: @retro-face;
      border:           0px 2px 2px 0px;
      border-color:     @retro-dark;
      border-radius:    0px;
  }

  mainbox {
      children:         [ textbox-title, field-outer, list-outer ];
      spacing:          6px;
      padding:          4px;
      background-color: @retro-face;
      border:           2px 0px 0px 2px;
      border-color:     @retro-light;
      border-radius:    0px;
  }

  textbox-title {
      content:          "udiskie";
      expand:           false;
      padding:          3px 5px;
      background-color: @retro-navy;
      text-color:       @retro-title-fg;
      vertical-align:   0.5;
      border-radius:    0px;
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
      scrollbar:        false;
      fixed-height:     false;
      padding:          2px;
      background-color: @retro-field;
      border:           2px 0px 0px 2px;
      border-color:     @retro-shadow;
      border-radius:    0px;
  }

  element {
      padding:       2px 6px;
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
      background-color: inherit;
      text-color:       inherit;
      border-radius:    0px;
  }
RASI

Part  = Struct.new(:path, :label, :size, :fstype, :mountpoint)
Drive = Struct.new(:path, :title, :size, :parts)

# ---------------------------------------------------------------- helpers

def which?(cmd)
  ENV.fetch('PATH', '').split(File::PATH_SEPARATOR).any? do |dir|
    File.executable?(File.join(dir, cmd))
  end
end

def notify(title, body = nil, urgent: false)
  warn [title, body].compact.join(': ')
  return unless which?('notify-send')

  cmd = ['notify-send', '-a', 'udiskie-rofi']
  cmd += ['-u', 'critical'] if urgent
  cmd << title
  cmd << body if body && !body.empty?
  system(*cmd, out: File::NULL, err: File::NULL)
end

def last_line(text)
  text.to_s.lines.map(&:strip).reject(&:empty?).last.to_s
end

# Returns [success?, stdout, last line of stderr]
def run(*cmd)
  out, err, status = Open3.capture3(*cmd)
  [status.success?, out.strip, last_line(err)]
end

def clean(text)
  text.to_s.gsub(/\s+/, ' ').strip
end

def truthy?(value)
  [true, 1, '1', 'true'].include?(value)
end

def system_mount?(part)
  SYSTEM_MOUNT.match?(part.mountpoint.to_s)
end

# ---------------------------------------------------------------- devices

def external?(disk)
  truthy?(disk['rm']) || truthy?(disk['hotplug']) || disk['tran'] == 'usb'
end

def drive_title(disk)
  model = clean(disk['model'])
  name  = File.basename(disk['name'])
  model.empty? ? name : "#{model} (#{name})"
end

# Walks the lsblk tree and returns every mountable filesystem below (or at) node.
# A LUKS container that is already unlocked is skipped: its cleartext child is
# what gets mounted/unmounted (udiskie-umount re-locks it automatically).
def collect_parts(node)
  children = node['children'] || []
  fstype   = node['fstype']
  own = fstype && !IGNORED_FS.include?(fstype) &&
        !(fstype == 'crypto_LUKS' && !children.empty?)

  parts = own ? [Part.new(node['name'], node['label'], node['size'], fstype, node['mountpoint'])] : []
  parts + children.flat_map { |child| collect_parts(child) }
end

def load_drives(include_internal:)
  columns = 'NAME,LABEL,SIZE,FSTYPE,MOUNTPOINT,TYPE,RM,HOTPLUG,TRAN,MODEL'
  out, err, status = Open3.capture3('lsblk', '--json', '--paths', '-o', columns)
  abort "lsblk failed: #{err}" unless status.success?

  JSON.parse(out).fetch('blockdevices', []).filter_map do |disk|
    next unless disk['type'] == 'disk'
    next unless include_internal || external?(disk)

    Drive.new(disk['name'], drive_title(disk), disk['size'], collect_parts(disk))
  end
end

# ---------------------------------------------------------------- rofi

# Width in characters: as wide as the longest row (or the prompt + a bit of
# room for typing), plus padding. Kept between 20 and 80 so it never gets huge.
def menu_width(prompt, rows)
  longest = [rows.map(&:length).max.to_i, prompt.length + 12].max
  (longest + 4).clamp(20, 80)
end

def rofi_pick(prompt, rows)
  lines = rows.length.clamp(1, 12)
  size  = "window { width: #{menu_width(prompt, rows)}ch; } listview { lines: #{lines}; }"

  Tempfile.create(['udiskie-rofi', '.rasi']) do |theme|
    theme.write(ROFI_THEME)
    theme.flush

    cmd = ['rofi', '-dmenu', '-i', '-no-custom', '-format', 'i', '-p', prompt,
           '-l', lines.to_s, '-theme', theme.path, '-theme-str', size]
    cmd += Shellwords.split(ENV.fetch('UDISKIE_ROFI_ARGS', ''))

    out, err, status = Open3.capture3(*cmd, stdin_data: rows.join("\n"))
    unless status.success? # Escape gives an empty stderr; a broken theme does not
      notify('rofi failed', last_line(err), urgent: true) if err =~ /error|fail/i
      return nil
    end

    out.strip.empty? ? nil : Integer(out.strip)
  end
end

def part_row(part, mounted: false)
  label = clean(part.label)
  label = "#{label}  " unless label.empty?
  detail = mounted ? part.mountpoint : part.fstype
  "#{File.basename(part.path)}  #{label}#{part.size}  #{detail}"
end

def drive_row(drive)
  mounted = drive.parts.count(&:mountpoint)
  note = mounted.zero? ? '' : "  (#{mounted} mounted)"
  "#{drive.title}  #{drive.size}#{note}"
end

def pick_action
  idx = rofi_pick('udiskie', ACTIONS.values)
  idx && ACTIONS.keys[idx]
end

# ---------------------------------------------------------------- actions

def mount(part)
  name = File.basename(part.path)
  ok, _out, err = run('udiskie-mount', part.path)
  return notify("Could not mount #{name}", err, urgent: true) unless ok

  _ok, target, = run('findmnt', '-n', '-l', '-o', 'TARGET', '-S', part.path)
  notify("Mounted #{name}", target.lines.first.to_s.strip)
end

def unmount(part)
  name = File.basename(part.path)
  ok, _out, err = run('udiskie-umount', part.path)
  return notify("Could not unmount #{name}", err, urgent: true) unless ok

  notify("Unmounted #{name}")
end

def power_off(drive)
  mounted = drive.parts.select(&:mountpoint)
  unless mounted.empty?
    ok, _out, err = run('udiskie-umount', *mounted.map(&:path))
    return notify("Could not unmount #{drive.title}", err, urgent: true) unless ok
  end

  ok, _out, err = run('udisksctl', 'power-off', '-b', drive.path)
  return notify("Could not power off #{drive.title}", err, urgent: true) unless ok

  notify("Powered off #{drive.title}", 'Safe to unplug')
end

# ---------------------------------------------------------------- main

def main
  return puts(USAGE) if ARGV.include?('-h') || ARGV.include?('--help')

  include_internal = !ARGV.delete('--all').nil?
  action = ARGV.shift

  missing = REQUIRED.reject { |cmd| which?(cmd) }
  unless missing.empty?
    notify('udiskie-rofi', "Missing: #{missing.join(', ')}", urgent: true)
    exit 1
  end

  action ||= pick_action
  return unless action # cancelled
  abort USAGE unless ACTIONS.key?(action)

  drives = load_drives(include_internal: include_internal)
  parts  = drives.flat_map(&:parts)

  entries =
    case action
    when 'mount'
      parts.reject(&:mountpoint).map { |part| [part_row(part), part] }
    when 'unmount'
      parts.select { |part| part.mountpoint && !system_mount?(part) }
           .map { |part| [part_row(part, mounted: true), part] }
    when 'poweroff'
      drives.reject { |drive| drive.parts.any? { |part| system_mount?(part) } }
            .map { |drive| [drive_row(drive), drive] }
    end

  if entries.empty?
    notify('udiskie-rofi', "Nothing to #{ACTIONS[action].downcase}")
    return
  end

  idx = rofi_pick(ACTIONS[action], entries.map(&:first))
  return unless idx

  target = entries[idx].last
  case action
  when 'mount'    then mount(target)
  when 'unmount'  then unmount(target)
  when 'poweroff' then power_off(target)
  end
end

main if $PROGRAM_NAME == __FILE__
