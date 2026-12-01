#importonce

// C64_TEST_SCRIPTED_SLOT2_SAVE_PRODUCT is intentionally omitted here: that
// smoke test must exercise the real slot prompt before saving.
#if C64_UNIT_TEST || C64_TEST_SCRIPTED_DISK_SETUP_THEN_LOAD_PRODUCT || PLUS4_TEST_SCRIPTED_SINGLE_DRIVE_SAVE_RETURN_PRODUCT
#define BYPASS_SLOT_PROMPT
#endif
