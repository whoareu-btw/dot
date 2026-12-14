#!/usr/bin/env bash

options=" Lock\n󰒲 Suspend\n󰍃 Logout\n Reboot\n Poweroff"

styling='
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
    width:            15em;
    location:         center;
    anchor:           center;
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
    content:          "Exit";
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
    placeholder:       "Search...";
    placeholder-color: @retro-shadow;
    text-color:        @retro-ink;
    border-radius:     0px;
}

list-outer {
    children:      [ listview ];
    border:        0px 2px 2px 0px;
    border-color:  @retro-light;
    border-radius: 0px;
}

listview {
    lines:            5;
    fixed-height:     true;
    dynamic:          false;
    scrollbar:        false;
    spacing:          0px;
    padding:          2px;
    background-color: @retro-field;
    border:           2px 0px 0px 2px;
    border-color:     @retro-shadow;
    border-radius:    0px;
}

element {
    padding:       5px 7px;
    spacing:       8px;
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
    vertical-align:   0.5;
    background-color: transparent;
    text-color:       inherit;
    border-radius:    0px;
}
'

chosen=$(echo -e "$options" | rofi -dmenu -i -p "󱄉 " -theme-str "$styling")

case "$chosen" in
    " Lock")
      swaylock -f -c 000000
      ;;
    "󰒲 Suspend")
      systemctl suspend
      ;;
    "󰍃 Logout")
      labwc -e
      ;;
    " Reboot")
      systemctl reboot
      ;;
    " Poweroff")
      systemctl poweroff
      ;;
    *)
      exit 0
      ;;
esac
