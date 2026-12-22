; Boots OS-65D through the card: the ROM's D, then BEXEC* line 1 installs
; FujiNet BASIC; 9 at its menu leaves BASIC at Ok, LIST and NEW unlocked.
; (The C1P's 32x32 video memory never shows the menu's last lines.)
wait "D/C/W/M" 10
key "SHIFT LOCK"
type D
wait "Tutorial disk five" 90
sleep 3
type 9\r
wait "system is now open" 30
wait "Ok" 10
type NEW\r
sleep 1
