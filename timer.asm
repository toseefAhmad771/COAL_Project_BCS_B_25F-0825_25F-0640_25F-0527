; timer.asm - Module 8: timer interrupt and the game clock
;
; The PC's timer chip normally interrupts 18.2 times a second. We speed it up to
; 30 times a second and take over interrupt 8. The handler counts ticks, and passes 18.2 of
; every 30 interrupts on to the BIOS so the DOS clock keeps correct time.
; The game loop waits for a new tick before each frame, so the game runs at 30 frames
; per second, and counts frames to make a 1-second clock.

; DATA
;   old_int8  : far pointer to the BIOS timer handler we replaced.
;   tm_on     : 1 while our handler is installed.
;   tick      : increases by 1 on EVERY timer interrupt (30 per second). Free-running, wraps at 65536.
;   last_tick : the value of tick the game loop has already accounted for (see wait_tick).
;   time_left : the level clock in whole seconds (counts down from START_TIME).
;   clock_sub : frames counted inside the current second (0..29).
;   time_up   : set to 1 when time_left reaches 0 (health_update turns that into Mario's death).
old_int8  dd 0              ; the BIOS timer handler we replaced
tm_on     db 0              ; 1 once our handler is installed
tick      dw 0              ; counts up by one every timer interrupt (wraps at 65536)
last_tick dw 0              ; the tick the game loop has already used
time_left dw START_TIME     ; level clock in seconds (manual: 300, counts down)
clock_sub db 0              ; frames counted inside the current second
time_up   db 0              ; set to 1 when time_left reaches 0

; ---------- tm_isr: runs on every timer interrupt (INT 08h) ----------
; The BIOS wants INT 8 once per 65536 timer-chip counts (18.2 times a second) to keep the DOS clock.
; We interrupt every PIT_DIV counts instead, so we add PIT_DIV to bios_acc each time. When the
; 16-bit sum overflows (carry), 65536 counts have passed and we hand that one interrupt to the BIOS.
bios_acc  dw 0              ; counts since the BIOS last got an interrupt

; Timer interrupt service routine (replaces the BIOS handler on INT 08h).
; Fires PIT_DIV timer-chip counts apart = 30 times a second. Each time it does three things:
;   1. tick++ (the game loop waits on this),
;   2. bios_acc += PIT_DIV. When this 16-bit sum overflows (carry), 65536 chip counts have passed since the
;      BIOS last saw an interrupt = exactly one of the original 18.2 Hz ticks, so we JUMP to the BIOS handler
;      (which sends the EOI and executes IRET itself). That keeps the DOS clock correct.
;   3. otherwise send the EOI ourselves and return.
; DS is unknown at interrupt time, so variables use the CS: prefix.
tm_isr:
    inc  word [cs:tick]             ; CS: override, because DS is unknown here
    add  word [cs:bios_acc], PIT_DIV
    jc   .bios                      ; overflow: this one is also the BIOS's tick
    push ax
    mov  al, 20h                    ; End Of Interrupt
    out  20h, al
    pop  ax
    iret                        ; return to the interrupted code
.bios:
    jmp  far [cs:old_int8]          ; the BIOS handler sends the EOI and does the iret itself

; ---------- pit_set: AX = divisor for the timer chip (0 means 65536 = the normal 18.2 Hz) ----------
; Program timer chip channel 0 with a new divisor. The chip counts at 1,193,182 Hz and interrupts once per
; "divisor" counts, so interrupts per second = 1193182 / divisor. A divisor of 0 means 65536 (18.2 Hz).
; Input  : AX = divisor.   Output : none.   Preserves all registers.
; Ports  : 43h = control (36h = channel 0, send low byte then high byte, square wave); 40h = channel 0 data.
; CLI/STI keep an interrupt from arriving between the three OUT instructions.
pit_set:
    push ax
    push bx
    mov  bx, ax                 ; keep the divisor: AL/AH are reused for the port writes
    cli                             ; the three writes below must not be interrupted
    mov  al, 36h                    ; channel 0, low byte then high byte, square wave
    out  43h, al
    mov  ax, bx
    out  40h, al                    ; low byte of the divisor
    mov  al, ah
    out  40h, al                    ; high byte
    sti
    pop  bx
    pop  ax
    ret

; ---------- tm_install: take over INT 8, then speed the timer up to 30 Hz ----------
; Take over INT 08h, then speed the timer up from 18.2 Hz to TICK_HZ = 30 Hz.
; The vector is hooked BEFORE the speed change so the faster interrupts already reach our handler.
; last_tick is synchronised with tick so the first wait_tick does not see a pile of old ticks.
; Input  : none.   Output : none.   Preserves all registers.   Must be matched by tm_uninstall.
tm_install:
    push ax
    push bx
    push dx
    push es
    mov  ax, 3508h                  ; DOS: get interrupt vector 8 -> ES:BX
    int  21h
    mov  [old_int8], bx
    mov  [old_int8+2], es
    mov  dx, tm_isr
    mov  ax, 2508h                  ; DOS: set interrupt vector 8
    int  21h
    mov  byte [tm_on], 1
    mov  ax, PIT_DIV
    call pit_set                    ; from now on 30 interrupts per second
    mov  ax, [tick]
    mov  [last_tick], ax
    pop  es
    pop  dx
    pop  bx
    pop  ax
    ret

; ---------- tm_uninstall: normal speed first, then give INT 8 back (safe to call twice) ----------
; Undo tm_install in the OPPOSITE order: first the chip back to 18.2 Hz (divisor 0), then the BIOS handler
; back into the vector. Does nothing if never installed. Safe to call twice.   Preserves all registers.
tm_uninstall:
    cmp  byte [tm_on], 0
    je   .done
    push ax
    push dx
    push ds
    xor  ax, ax                     ; divisor 0 = 65536 = the original 18.2 Hz
    call pit_set
    lds  dx, [old_int8]
    mov  ax, 2508h
    int  21h
    pop  ds
    pop  dx
    pop  ax
    mov  byte [tm_on], 0
.done:
    ret

; ---------- wait_tick: wait for a new tick; AX = how many ticks have passed since the last call ----------
; Normally 1. If drawing the last frame took longer than a tick it is 2, 3, ... (at most MAX_STEPS),
; and the game loop then runs that many updates, so the game keeps its speed on a slow machine.
; Block until at least one new tick has happened.   (Module 8's link between hardware time and the game.)
; Output : AX = number of ticks since the previous call (1 normally; 2, 3 ... if the last frame was slow),
;          limited to MAX_STEPS. The game loop runs that many updates.
; Method : take ONE snapshot of tick in BX (the interrupt can change it between two reads), subtract
;          last_tick (16-bit subtraction handles wrap-around), spin while the answer is 0.
; Preserves everything except AX.
wait_tick:
    push bx
.spin:
    mov  bx, [tick]                 ; one snapshot of the counter (the interrupt changes it behind our back)
    mov  ax, bx
    sub  ax, [last_tick]            ; ticks since last time (wraps correctly)
    jz   .spin                      ; none yet: keep waiting
    mov  [last_tick], bx
    cmp  ax, MAX_STEPS
    jbe  .done                  ; AX <= MAX_STEPS: use it as is
    mov  ax, MAX_STEPS              ; far behind: do not try to catch up completely
.done:
    pop  bx
    ret

; ---------- clock_reset: back to a full level clock ----------
; Full level clock again: 300 seconds, no partial second, time_up cleared. Called by start_level.
clock_reset:
    mov  word [time_left], START_TIME
    mov  byte [clock_sub], 0
    mov  byte [time_up], 0
    ret

; ---------- clock_step: call once per frame while the level is running ----------
; Not calling it (paused, dying, winning) stops the clock.
; Advance the level clock by one UPDATE. Call it once per update while the level is running.
; After TICK_HZ (30) updates one second has passed -> time_left--. When it reaches 0, time_up = 1.
; NOT calling it (paused, dying, winning) stops the clock, which is how pausing stops time.
clock_step:
    inc  byte [clock_sub]       ; one more update inside this second
    cmp  byte [clock_sub], TICK_HZ
    jb   .done                      ; not a full second yet
    mov  byte [clock_sub], 0
    cmp  word [time_left], 0
    je   .done
    dec  word [time_left]
    jnz  .done
    mov  byte [time_up], 1          ; the clock just hit 0
.done:
    ret
