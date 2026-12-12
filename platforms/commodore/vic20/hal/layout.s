#importonce
// VIC-20 layout HAL constants. Keep in sync with ../screen.s.
// Hybrid VIC-I modes (same on UltiMem and Penultimate+3dcr):
//   Native 24x24 color ($9005=$C2) for Boot, Title, Disk Setup, Gen/Save, and Gameplay:
//     Rows 0-1:   2-line wrapped message bar
//     Rows 2-19:  24x18 color dungeon/town viewport
//     Row  20:    Input prompt line
//     Rows 21-23: 3-line compact native bottom HUD
//   Bitmap 40x24 monochrome ($9005=$CC) for Chargen, Stores, Home, Modals, Help, Legal.

.const hal_layout_screen_cols = 40
.const hal_layout_screen_rows = 24
.const hal_layout_viewport_x = 0
.const hal_layout_viewport_y = 2
.const hal_layout_viewport_w = 24
.const hal_layout_viewport_h = 18
.const hal_layout_msg_row = 0
.const hal_layout_status_row = 21
.const hal_layout_input_row = 20
.const hal_layout_map_cols = 80
.const hal_layout_map_rows = 48
.const hal_layout_dungeon_max_rooms = 8
.const hal_layout_max_monsters = 32
#define HAL_LAYOUT_MAX_MONSTERS
.const hal_layout_dungeon_overlap_local = 0
.const hal_layout_visibility_force_redraw = 0
.const hal_layout_dungeon_door_scan_base = $0500
.const hal_layout_dungeon_door_scan_limit = $0580
.const hal_layout_store_price_col = 31
.const hal_layout_equipment_title_col = 15
.const hal_layout_equipment_footer_col = 12
.const hal_layout_equipment_wrap = 1
#define HAL_LAYOUT_EQUIPMENT_WRAP
.const hal_layout_inventory_title_col = 15
.const hal_layout_inventory_footer_col = 12
.const hal_layout_inventory_select_col = 14
.const hal_layout_inventory_identify_col = 7
.const hal_layout_character_title_col = 12
.const hal_layout_character_wizard_col = 32
.const hal_layout_character_footer_col = 10
.const hal_layout_character_background_col = 1
.const hal_layout_character_col_l = 1
.const hal_layout_character_col_name = 7
.const hal_layout_character_col_mid = 18
.const hal_layout_character_col_r = 22
.const hal_layout_character_stat_col0 = 1
.const hal_layout_character_stat_col1 = 14
.const hal_layout_character_stat_col2 = 27
.const hal_layout_title_art_col_offset = 0
.const hal_layout_wizard_compact_menu = 0
.const hal_layout_wizard_40col_menu = 1
#define HAL_LAYOUT_WIZARD_40COL_MENU
.const hal_layout_wizard_title_col = 14
.const hal_layout_wizard_menu_col = 4
.const hal_layout_wizard_footer_col = 14
.const hal_layout_status_row21_name_col = 0
.const hal_layout_status_row21_lv_col = 28
.const hal_layout_status_row21_dl_col = 34
.const hal_layout_status_row22_st_col = 0
.const hal_layout_status_row22_in_col = 7
.const hal_layout_status_row22_wi_col = 14
.const hal_layout_status_row22_dx_col = 21
.const hal_layout_status_row22_co_col = 28
.const hal_layout_status_row22_ch_col = 35
.const hal_layout_status_row23_hp_col = 0
.const hal_layout_status_row23_mp_col = 11
.const hal_layout_status_row23_ac_col = 22
.const hal_layout_status_row23_au_col = 29
.const hal_layout_title_load_uses_cache = 0
.const hal_layout_title_art_bank1_source = 1
#define HAL_LAYOUT_TITLE_ART_BANK1_SOURCE
.const hal_layout_title_reverse_space_attr = 0
