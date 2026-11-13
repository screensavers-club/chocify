#pragma once

// lets get_permissive_hold() in keymap.c exclude the Backspace/mouse layer-tap
#define PERMISSIVE_HOLD_PER_KEY

// home-row style Ctrl (A ;) and Option (X .): see get_chordal_hold / get_flow_tap_term in keymap.c
#define CHORDAL_HOLD
#define FLOW_TAP_TERM 150
