; keyboard.asm - Module 7: our own keyboard interrupt handler
;
; Each key has one byte in two tables, indexed by its scancode (0-127):
;   key_down[sc]  = 1 while the key is held, 0 when it is up
;   key_press[sc] = 1 once for each NEW press, until key_hit reads it
; The handler only fills the tables. The game reads them whenever it likes.

; DATA
;   old_int9  : far pointer (offset, then segment) of the BIOS keyboard handler we replaced.
;   kb_on     : 1 while our handler is installed, so uninstall is safe to call twice.
;   key_down  : 128 bytes, one per scancode. 1 while the key is physically held.
;   key_press : 128 bytes. Set to 1 once per NEW press and cleared by whoever reads it (key_hit).
;               "held" is for continuous actions (walking), "pressed" for one-shot actions (jump, menu).
; SCANCODES : a key sends one byte when pressed (the scancode, 0-127) and the same byte with bit 7 set
;             (OR 80h) when released. Arrow keys on a modern keyboard first send an E0 prefix byte; this
;             handler simply treats E0 as an ordinary scancode (60h) that the game never reads.
old_int9  dd 0              ; the BIOS handler we replaced (offset, then segment)
kb_on     db 0              ; 1 once our handler is installed
key_down  times 128 db 0
key_press times 128 db 0

; ---------- kb_isr: runs every time the keyboard sends a byte (INT 09h) ----------
; It can interrupt the game at any instruction, and DS is unknown here, so every
; access to our tables uses the CS: override (a .COM has code and data in one segment).
; Keyboard interrupt service routine (replaces the BIOS handler on INT 09h).
; Runs by itself every time the keyboard controller has a byte, at ANY point of the game, so it must:
;   * save every register it changes and leave with IRET,
;   * not rely on DS (unknown when the interrupt hits) -> every access to our tables uses the CS: prefix,
;   * send End-Of-Interrupt (EOI) to the interrupt controller or the keyboard will never interrupt again.
; Logic  : read port 60h; release bit set -> clear key_down; otherwise set key_press only if the key was
;          not already down (otherwise it is keyboard auto-repeat, not a new press), then set key_down.
kb_isr:
    push ax
    push bx
    in   al, 60h                    ; scancode from the keyboard controller
    mov  bl, al                 ; keep a copy of the raw byte for the release test
    and  bx, 007Fh                  ; BX = scancode without the release bit (also clears BH)
    test al, 80h                    ; bit 7 set = the key was released
    jnz  .release
    cmp  byte [cs:key_down+bx], 0
    jne  .held                      ; already down: keyboard auto-repeat, not a new press
    mov  byte [cs:key_press+bx], 1  ; a fresh press
.held:
    mov  byte [cs:key_down+bx], 1
    jmp  .eoi
.release:
    mov  byte [cs:key_down+bx], 0
.eoi:
    mov  al, 20h                    ; End Of Interrupt: tell the interrupt controller we are done
    out  20h, al                    ; without this the keyboard never interrupts again
    pop  bx
    pop  ax
    iret                        ; return to whatever the game was doing

; ---------- kb_install: save the old INT 9 vector and point it at kb_isr ----------
; Hook INT 09h.  DOS function 35h returns the current vector in ES:BX (saved in old_int9 so we can
; restore it); function 25h sets a new one to DS:DX (DS = CS in a .COM, so DX = offset of kb_isr is enough).
; Input  : none.   Output : none.   Preserves all registers.   Must be matched by kb_uninstall.
kb_install:
    push ax
    push bx
    push dx
    push es
    mov  ax, 3509h                  ; DOS: get interrupt vector 9 -> ES:BX
    int  21h
    mov  [old_int9], bx         ; save the BIOS handler offset ...
    mov  [old_int9+2], es       ; ... and its segment
    mov  dx, kb_isr                 ; DS:DX = our handler (DS = CS in a .COM)
    mov  ax, 2509h                  ; DOS: set interrupt vector 9
    int  21h
    mov  byte [kb_on], 1
    pop  es
    pop  dx
    pop  bx
    pop  ax
    ret

; ---------- kb_uninstall: give INT 9 back to the BIOS (safe to call twice) ----------
; Give INT 09h back to the BIOS using the vector saved by kb_install. LDS loads DS and DX from the saved
; far pointer in one instruction; DS is restored right after the DOS call.
; Does nothing if the handler was never installed. Safe to call twice.   Preserves all registers.
; Forgetting this call leaves a dangling interrupt vector and locks DOSBox.
kb_uninstall:
    cmp  byte [kb_on], 0
    je   .done                      ; never installed, nothing to undo
    push ax
    push dx
    push ds
    lds  dx, [old_int9]             ; DX = old offset, DS = old segment
    mov  ax, 2509h
    int  21h
    pop  ds
    pop  dx
    pop  ax
    mov  byte [kb_on], 0
.done:
    ret

; ---------- key_hit(scancode) -> AX = 1 if the key was newly pressed since the last check ----------
; Was this key newly pressed since the last time anyone asked?
; Stack  : push scancode, call  ->  scancode [bp+4]   (RET 2)
; Output : AX = 1 or 0.  The flag is cleared by the read, so one press is reported exactly once.
; Trick  : XCHG swaps AL (=0) with the memory byte in ONE instruction. An interrupt can only arrive between
;          instructions, so kb_isr can never slip in between the "read" and the "clear".
; Preserves everything except AX.
key_hit:
    push bp
    mov  bp, sp
    push bx
    mov  bx, [bp+4]             ; BX = scancode argument
    and  bx, 7Fh                ; keep it inside the 0..127 table
    xor  ax, ax                 ; AX = 0: the value to store AND the default result
    xchg [key_press+bx], al         ; read the flag and clear it in one step, so the handler can't slip in between
    pop  bx
    pop  bp
    ret  2

; ---------- key_flush: forget all "new press" flags ----------
; Call this when the game changes state (title -> playing, and so on), so a press
; made earlier cannot be mistaken for a press in the new state.
; Forget all pending "new press" flags (zero the 128 bytes of key_press with REP STOSB).
; Called by every state change, so a press made in one state can never be mistaken for a press in the next
; (for example the Enter that started the game must not also trigger something in PLAYING).
; Held keys (key_down) are NOT touched.   Preserves all registers.
key_flush:
    push ax
    push cx
    push di
    push es
    push ds                     ; ES = DS: STOSB writes to ES:DI
    pop  es                         ; ES = DS (one segment in a .COM)
    mov  di, key_press          ; start of the "new press" table
    mov  cx, 128                ; one byte per scancode
    xor  al, al
    rep  stosb
    pop  es
    pop  di
    pop  cx
    pop  ax
    ret
