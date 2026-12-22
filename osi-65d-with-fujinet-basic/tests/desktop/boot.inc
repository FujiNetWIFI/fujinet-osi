; The disk through CONFIG (drive A read-only), BEXEC* installs FujiNet BASIC,
; 9 opens BASIC. (The desktop shows video memory's first 1K; OS-65D's lines
; run on into the second, so a check stays near the top of the screen.)
wait "HOST SLOTS" 60
sleep 1
type \r
wait "OS65DFN.65D" 30
sleep 1
type D
sleep 1
type \r
wait "RET R/O W R/W" 20
sleep 1
type \r
wait "ESC BACK TO THE HOSTS" 20
sleep 1
key ESC 0.3
wait "HOST SLOTS" 20
sleep 1
key ESC 0.3
key "SHIFT LOCK"
wait "Tutorial disk five" 120
sleep 8
type 9\r
wait "open for modif" 60
sleep 2
type NEW\r
sleep 2
