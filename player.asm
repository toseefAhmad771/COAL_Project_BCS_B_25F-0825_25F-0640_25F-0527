; player.asm - Module 9: Mario's movement and physics, and Module 6: the camera
;
; Numbers use FIXED POINT: a whole number of pixels plus a fraction, kept in integers.
;   Velocity is 8.8 (signed): high byte = whole pixels per frame, low byte = 1/256ths.
;       0180h = 1.5 px/frame.  FA80h = -5.5 px/frame (two's complement).
;   Position needs more range (the level is 960 pixels wide, but 8.8 stops at 256),
;   so it is two words: the fraction (lo) and the whole pixels (hi) = a 16.16 number.

; MARIO'S STATE (all positions are WORLD coordinates in pixels, measured from the top-left of the level;
; the screen position is mx_hi - camera_x). x and y are 16.16 numbers split over two words: the "_hi" word
; is the whole pixel you can use for drawing and tile lookups, the "_lo" word is the hidden fraction that
; lets him move at 1.5 or 0.125 pixels per frame.
mx_lo     dw 0              ; x position: fraction
mx_hi     dw 0              ;             whole pixels (world x of Mario's left edge)
my_lo     dw 0              ; y position: fraction
my_hi     dw 0              ;             whole pixels (world y of Mario's top edge)
vx        dw 0              ; velocity, 8.8 signed
vy        dw 0
facing    db 0              ; 0 = right, 1 = left
on_ground db 0              ; 1 while standing on something
player_h  dw 16             ; 16 = Small Mario, 32 = Super Mario
player_dead db 0            ; 1 = Mario fell out of the picture (into a pit)

; ---------- player_reset: Mario at the start of the level ----------
; Put Mario at the start of the level: small, standing, facing right, not dead, no pending head bump.
; x = 32 (map column 2), y = 144 (map row 9, so his feet are on the ground at y = 160).
; Called by start_level. Input/Output : none.
player_reset:
    mov  word [mx_lo], 0
    mov  word [mx_hi], 32           ; map column 2
    mov  word [my_lo], 0
    mov  word [my_hi], 144          ; standing on map row 9
    mov  word [vx], 0
    mov  word [vy], 0
    mov  byte [facing], 0
    mov  byte [on_ground], 0
    mov  word [player_h], 16
    mov  byte [player_dead], 0
    mov  byte [bump_flag], 0
    ret

; ---------- move_axis: add a velocity to a position ----------
; SI = address of the position's fraction word (the whole-pixel word is the next word)
; AX = velocity (8.8, signed). Result: position += velocity.
; REGISTER CALL.  position += velocity, as a 32-bit addition.
; Input  : SI = address of the position's FRACTION word (the whole-pixel word is the next word, [si+2])
;          AX = velocity, 8.8 fixed point, signed (high byte = whole pixels per frame)
; Output : the two position words are updated. AX, DX preserved.
; Why it works: a position is 16.16 and a velocity is 8.8, so velocity * 256 lines the two up.
;          That product's low word  = velocity << 8   (DX)  -> added to the fraction word,
;          and its high word        = velocity >> 8   (AX, arithmetic shift so the sign is kept)
;          -> added to the pixel word together with the carry (ADC) out of the fraction addition.
; Also used for enemies, shells and the mushroom, which store their positions the same way.
move_axis:
    push ax
    push dx
    mov  dx, ax
    shl  dx, 8                      ; the fraction part of the step (velocity's low byte moved up)
    sar  ax, 8                      ; the whole-pixel part of the step, sign kept
    add  [si], dx                   ; 32-bit addition in two steps: fractions first ...
    adc  [si+2], ax                 ; ... then pixels plus the carry from the fractions
    pop  dx
    pop  ax
    ret

; ---------- player_update: one frame of Mario's movement ----------
; STEP 3 of the frame: read the keys, change the velocity, move Mario, resolve collisions.
; Input  : none (reads key_down / key_press and Mario's variables).
; Output : updates mx_*, my_*, vx, vy, facing, on_ground, player_dead.   Preserves all registers.
; Four parts, in this order:
;   1. HORIZONTAL  Right/Left add or subtract WALK_ACC per frame; with neither or both keys, FRICTION
;                  slows him toward 0 without overshooting. Speed is then clamped to +-MAX_WALK
;                  (or +-MAX_RUN while Shift is held).
;   2. VERTICAL    Space pressed (a NEW press) on the ground starts a jump (vy = JUMP_START, negative = up).
;                  If Space is released while still rising fast, the rise is cut to JUMP_CUT (short hop).
;                  Gravity is added every frame, capped at MAX_FALL (terminal velocity).
;   3. MOVE        Axis by axis, as the manual requires: move X, keep him inside the level and not left of
;                  the camera, collide_x; then move Y, collide_y, ground_probe.
;   4. PIT         If his top is below the picture (y >= 192) he fell into a pit: player_dead = 1.
player_update:
    push ax
    push bx
    push si

    ; ===== horizontal: keys change vx =====
    mov  bx, MAX_WALK               ; BX = speed limit
    cmp  byte [key_down+SC_LSHIFT], 0
    je   .limit_ok
    mov  bx, MAX_RUN                ; Shift held: run
.limit_ok:
    mov  al, [key_down+SC_RIGHT]  ; AL = 1 while Right is held
    mov  ah, [key_down+SC_LEFT] ; AH = 1 while Left is held
    cmp  al, ah                 ; equal = neither or both keys down
    je   .friction                  ; neither or both pressed: slow down
    or   al, al                 ; AL = 0 means it is Left that is held
    jz   .go_left
    add  word [vx], WALK_ACC        ; right: speed up
    mov  byte [facing], 0
    jmp  .clamp                 ; now limit the new speed
.go_left:
    sub  word [vx], WALK_ACC        ; left: speed up the other way
    mov  byte [facing], 1
    jmp  .clamp                 ; now limit the new speed
.friction:
    mov  ax, [vx]               ; AX = current speed
    or   ax, ax
    jz   .after_x                   ; already stopped
    js   .fric_neg              ; negative = moving left
    sub  ax, FRICTION               ; moving right: reduce
    jns  .fric_store            ; still positive: keep it
    xor  ax, ax                     ; would cross zero: stop instead
    jmp  .fric_store
.fric_neg:
    add  ax, FRICTION               ; moving left: reduce
    js   .fric_store
    xor  ax, ax
.fric_store:
    mov  [vx], ax
    jmp  .after_x
.clamp:                             ; keep -limit <= vx <= +limit
    mov  ax, [vx]               ; AX = speed after the acceleration
    cmp  ax, bx                 ; compare with +limit
    jle  .not_fast              ; not above +limit: fine
    mov  ax, bx                 ; too fast to the right: clamp to +limit
.not_fast:
    neg  bx                     ; BX = -limit
    cmp  ax, bx                 ; compare with -limit
    jge  .clamp_store           ; not below -limit: fine
    mov  ax, bx                 ; too fast to the left: clamp to -limit
.clamp_store:
    mov  [vx], ax
.after_x:

    ; ===== vertical: jump, gravity =====
    push SC_SPACE
    call key_hit                    ; AX = 1 if Space was newly pressed this frame
    or   ax, ax                 ; AX = 0: Space was not newly pressed
    jz   .no_jump
    cmp  byte [on_ground], 0
    je   .no_jump                   ; a jump only starts from the ground
    mov  word [vy], JUMP_START  ; launch upward (negative = up)
    mov  byte [on_ground], 0    ; now in the air
.no_jump:
    cmp  byte [key_down+SC_SPACE], 0  ; is Space still held?
    jne  .gravity                   ; still holding Space: keep the full jump
    cmp  word [vy], JUMP_CUT
    jge  .gravity                   ; already rising slower than the cut-off (signed compare)
    mov  word [vy], JUMP_CUT        ; Space let go early: cut the rise short
.gravity:
    add  word [vy], GRAVITY     ; gravity: fall speed grows every frame
    cmp  word [vy], MAX_FALL    ; terminal velocity check
    jle  .move
    mov  word [vy], MAX_FALL        ; terminal velocity
.move:

    ; ===== move and fix, one axis at a time (manual 5.6) =====
    mov  ax, [vx]               ; AX = horizontal velocity for this frame
    mov  si, mx_lo              ; SI -> x fraction word (move_axis wants this)
    call move_axis                  ; sideways first ...

    mov  ax, [camera_x]             ; not left of the screen's left edge (the camera never moves left)
    cmp  [mx_hi], ax            ; is Mario left of the camera edge?
    jge  .left_ok                   ; signed compare
    mov  [mx_hi], ax
    mov  word [mx_lo], 0
    mov  word [vx], 0
.left_ok:
    cmp  word [mx_hi], LEVEL_W-16   ; not past the end of the level
    jle  .right_ok
    mov  word [mx_hi], LEVEL_W-16
    mov  word [mx_lo], 0
    mov  word [vx], 0
.right_ok:
    call collide_x                  ; ... then push out of any wall

    mov  ax, [vy]
    mov  si, my_lo              ; SI -> y fraction word
    call move_axis                  ; then up/down ...
    call collide_y                  ; ... land on a floor or bump a ceiling
    call ground_probe               ; standing on something?

    cmp  word [my_hi], PLAY_H       ; below the bottom of the picture: fell into a pit
    jl   .alive                 ; signed: still inside the picture
    mov  byte [player_dead], 1
.alive:
    pop  si
    pop  bx
    pop  ax
    ret

; ---------- camera_update (Module 6): the screen follows Mario to the right, never back left ----------
; STEP 8: scroll the camera. Module 6.
; The camera follows Mario to the right once he passes screen x = 160 (camera = Mario's x - 160) and never
; moves left or beyond CAM_MAX (640 = the last 20 columns of the 60-column level).
; Input  : none.   Output : camera_x.   Preserves all registers.
; The comparison is signed on purpose: early in the level mx_hi - 160 is negative, which must count as
; "not further right than the camera".
camera_update:
    push ax
    mov  ax, [mx_hi]
    sub  ax, CAM_FOLLOW             ; where the camera would be if Mario sat at screen x = 160
    cmp  ax, [camera_x]
    jle  .done                      ; signed: not further right than now, so no change (never left)
    cmp  ax, CAM_MAX
    jbe  .set                   ; within the level: use it
    mov  ax, CAM_MAX                ; stop at the end of the level
.set:
    mov  [camera_x], ax         ; scroll
.done:
    pop  ax
    ret

; ---------- draw_player: world position -> screen position, then draw ----------
; STEP 9: draw Mario at his screen position.
; Blinking : while invuln has bit 2 set (4 updates on, 4 off) nothing is drawn, so he flashes for the
;            2 seconds after being shrunk.
; Picture  : 16x16 for Small, 16x32 for Super (player_h picks which). Facing left = mirror flag 1.
; Screen x : mx_hi - camera_x.   Screen y : my_hi (the world rows are the screen rows).
; Input/Output : none.   Preserves all registers.
draw_player:
    test byte [invuln], 4           ; protected after a hit: Mario blinks (hidden 4 updates out of 8)
    jz   .visible               ; bit 2 clear: draw him this frame
    ret
.visible:
    push ax
    mov  ax, spr_mario_s
    cmp  word [player_h], 16
    je   .picked                ; Small Mario: keep the 16x16 picture
    mov  ax, spr_mario_b            ; Super Mario: the 16x32 picture
.picked:
    push ax                         ; picture
    mov  ax, [mx_hi]
    sub  ax, [camera_x]
    push ax                         ; screen x = world x - camera x
    push word [my_hi]               ; y (the screen shows the world's rows directly)
    push word [player_h]            ; height
    mov  al, [facing]
    xor  ah, ah
    push ax                         ; mirrored when facing left
    call draw_sprite
    pop  ax
    ret
