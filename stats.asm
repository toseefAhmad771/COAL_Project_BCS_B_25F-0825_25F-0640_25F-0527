; stats.asm - Module 13, part 1: score, coins, lives and the health rules
;
; THE WHOLE PART IN FIVE LINES:
;   1. The score is a 32-bit number kept in two words (score_hi:score_lo); add_score adds with ADD
;      and ADC, and never lets it pass 999,999 (manual A.4).
;   2. Health is not a separate number: Small Mario is health 1 and Super Mario health 2, and
;      player_h (16 or 32) already says which one he is. The HUD hearts read player_h.
;   3. Enemies only RAISE hurt_flag (Module 11). health_update reads it once per update:
;      Super Mario shrinks to Small and is protected for 2 seconds (invuln), Small Mario dies.
;   4. The clock reaching 0 kills Mario at once, whatever his health (manual 5.10).
;   5. "Dying" is only the flag player_dead. Taking a life away and starting the next try belongs
;      to the state machine (Modules 14 and 15), which calls lose_life.

; DATA  The score is a 32-bit number stored as two words (little-endian order: low word first).
;       999,999 = 0F423Fh, so the high word never exceeds 0Fh. coins counts 0..99 (every 100th gives a life).
score_lo dw 0                       ; score, low word
score_hi dw 0                       ; score, high word
coins    dw 0                       ; coins collected (0..99)
lives    dw START_LIVES             ; lives left

; ---------- new_game_stats: a brand-new game (score 0, no coins, full lives) ----------
; Reset score, coins and lives for a brand-new game (called by go_title and new_game).
new_game_stats:
    mov  word [score_lo], 0
    mov  word [score_hi], 0
    mov  word [coins], 0
    mov  word [lives], START_LIVES
    ret

; ---------- add_score(points): score += points, never above 999,999 ----------
; score += points, never above 999,999.
; Stack  : push points, call  ->  points [bp+4]   (RET 2). Points are an unsigned 16-bit number (max used: 8000).
; Method : ADD the low word, then ADC 0 into the high word: ADC adds the CARRY from the first addition,
;          which is exactly how a 32-bit sum is built from two 16-bit steps.
; Cap    : high < 0Fh -> fine;  high > 0Fh -> over the cap;  high = 0Fh -> fine only if low <= 423Fh.
;          Over the cap: the score is set to exactly 0F423Fh (999,999).
; Preserves all registers.
add_score:
    push bp
    mov  bp, sp
    push ax
    mov  ax, [bp+4]
    add  [score_lo], ax             ; low word
    adc  word [score_hi], 0         ; high word + the carry out of the low word
    cmp  word [score_hi], MAX_SCORE_HI
    jb   .done                  ; high word < 0Fh: far below the cap
    ja   .cap                   ; high word > 0Fh: over the cap
    cmp  word [score_lo], MAX_SCORE_LO
    jbe  .done                  ; high word = 0Fh: ok while low word <= 423Fh
.cap:
    mov  word [score_hi], MAX_SCORE_HI
    mov  word [score_lo], MAX_SCORE_LO
.done:
    pop  ax
    pop  bp
    ret  2

; ---------- add_life: one extra life, never more than MAX_LIVES ----------
; One extra life, but never above MAX_LIVES (99). Called by coin_get on every 100th coin.
add_life:
    cmp  word [lives], MAX_LIVES
    jae  .done                      ; already 99: stay there (unsigned compare)
    inc  word [lives]
.done:
    ret

; ---------- lose_life: take one life away; AX = lives left ----------
; Take one life away (not below 0).   Output : AX = lives left. Called by upd_dying; 0 means GAME OVER.
lose_life:
    cmp  word [lives], 0        ; already 0? do not go negative
    je   .out
    dec  word [lives]           ; one life gone
.out:
    mov  ax, [lives]
    ret

; ---------- health_update: 5.13 steps 6 and 7 (timers, then win/loss conditions) ----------
; STEP 6-7 of the frame: timers and the health rules. Called once per update while PLAYING.
; Input  : none.   Output : may set player_dead, change player_h / my_hi / invuln, clear hurt_flag.
; Preserves all registers.
;   1. Count the invulnerability timer down.
;   2. Clock ran out (time_up) -> player_dead = 1, whatever his health.
;   3. hurt_flag was raised by an enemy this update (read once, then cleared):
;        Super Mario (player_h = 32)  -> becomes Small (16). my_hi += 16 so his FEET stay where they were
;                                        (his head comes down), and invuln = INVULN_FRAMES (2 seconds).
;        Small Mario                  -> player_dead = 1.
health_update:
    push ax
    cmp  word [invuln], 0       ; is the blink/protection timer running?
    je   .no_timer
    dec  word [invuln]              ; the 2 seconds of protection run down
.no_timer:
    cmp  byte [time_up], 0      ; did the level clock reach 0?
    je   .not_up
    mov  byte [player_dead], 1      ; the clock reached 0: dead, whatever his health
.not_up:
    cmp  byte [hurt_flag], 0    ; did an enemy hurt him this update?
    je   .done                  ; no: nothing more to do
    mov  byte [hurt_flag], 0        ; read it once, then clear it
    cmp  word [player_h], 32    ; Super Mario (height 32)?
    jne  .die                       ; Small Mario (health 1) loses his last point
    mov  word [player_h], 16        ; Super Mario (health 2) becomes Small ...
    add  word [my_hi], 16           ; ... the head comes down, the feet stay ...
    mov  word [invuln], INVULN_FRAMES   ; ... and he is protected for 2 seconds
    jmp  .done
.die:
    mov  byte [player_dead], 1
.done:
    pop  ax
    ret
