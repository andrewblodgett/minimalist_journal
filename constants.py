from ctypes import windll, byref, sizeof, c_int


TEST_DIR_NAME = "test_entries"
REAL_DIR_NAME = "saved_entries"

SOURCE_DIR = TEST_DIR_NAME

FONT = ("DM Mono", 16)

FOREGROUND_COLOR = "#FFFFFF"
BACKGROUND_COLOR = "#000000"#"#303030"

# This attribute is for windows 11
DWMWA_CAPTION_COLOR = 35

COLOR_1 = 0x00101010 # color should be in hex order: 0x00bbggrr