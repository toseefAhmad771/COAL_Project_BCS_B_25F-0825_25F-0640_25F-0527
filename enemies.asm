; enemies.asm - Module 11: enemies (Goombas, Koopas) and shells
;
; SIMPLE RULES (the whole module in six lines):
;   1. Enemies live in a fixed table of MAX_ENEMIES records, EN_SIZE bytes each.
;   2. An enemy walks sideways at a fixed height. It never falls.
;   3. It turns around when it meets a wall OR when the floor ahead ends.
;   4. Enemies far outside the screen are frozen (they "sleep" until the camera gets near).
;   5. Mario touching an enemy: falling onto it from above = stomp, anything else = Mario is hurt.
;   6. Goomba stomped -> flat, then gone.  Koopa stomped -> shell.  Touch a still shell -> it slides.
;      A sliding shell kills every enemy it hits.
;
; STATES (EN_STATE):  0 unused | 1 walking | 2 flat Goomba | 3 shell standing still | 4 shell sliding
;
; One record (all fields are words, so every field is read with a plain [bx+offset]):
;   +0 state   +2 type (0 Goomba, 1 Koopa)   +4 x fraction   +6 x whole pixels (world)
;   +8 y (whole pixels, never changes)   +10 vx (8.8 signed)   +12 timer   +14 spare
;
; BX always holds the ADDRESS of the record being worked on (base + displacement addressing).
; The x position is a 16.16 number like Mario's (fraction word, then whole-pixel word),
; so the same move_axis procedure from player.asm moves enemies too.

; ---------- the table, the speed table and the stomp-chain score table ----------
; DATA
;   enemy_table  : MAX_ENEMIES (8) records of EN_SIZE (16) bytes = 128 bytes. A record's state 0 = free.
;                  Only 14 bytes of each record are used (7 words); the last word is spare.
;   enemy_speed  : speed table indexed by TYPE * 2 (0 = Goomba 0.5 px/frame, 1 = Koopa 0.75 px/frame).
;   stomp_scores : points for the 1st, 2nd, 3rd ... stomp in one jump chain (100 ... 8000, manual 5.4).
;   stomp_chain  : stomps since Mario last touched the ground; used as the index (x2) into stomp_scores.
;   hurt_flag    : MAILBOX from this module to health_update (stats.asm): "an enemy hurt Mario".
;   invuln       : updates of protection left after Super Mario was hurt (it also makes him blink).
enemy_table  times MAX_ENEMIES*EN_SIZE db 0
enemy_speed  dw GOOMBA_SPD, KOOPA_SPD               ; indexed by type (index = type * 2)
stomp_scores dw 100, 200, 400, 500, 800, 1000, 2000, 4000, 8000   ; indexed by stomp_chain * 2
stomp_chain  dw 0                                   ; stomps in a row since Mario last touched the ground
hurt_flag    db 0                                   ; 1 = an enemy hurt Mario (Module 13 reacts, then clears it)
invuln       dw 0                                   ; frames of invulnerability left (health_update, Module 13, counts it down)

; spawn table: pairs of (type, map column), ended by 0FFh. Every enemy starts on map row 9.
; The level's enemies: pairs of (type, map column), ended by the marker 0FFh (so the list can have any
; length up to MAX_ENEMIES). Every enemy starts on map row 9, standing on the ground.
spawn_table:
    db TYPE_GOOMBA, 12
    db TYPE_GOOMBA, 18
    db TYPE_KOOPA,  24
    db TYPE_GOOMBA, 33
    db TYPE_GOOMBA, 40
    db TYPE_KOOPA,  48
    db 0FFh

; ---------- en_reset: empty the table, then create the enemies from spawn_table ----------
; Call it at the start of every level attempt (new game, and after losing a life).
; Empty the enemy table and create this level's enemies from spawn_table.
; Input  : none.   Output : none.   Preserves all registers.   Called by start_level.
; Steps  : REP STOSW clears all 128 bytes (every state = 0 = unused); reset stomp_chain, invuln, hurt_flag;
;          then for each spawn entry fill a record: type, vx = -speed (they start walking LEFT, toward
;          Mario), x = column * 16, y = 144, state = EN_WALK. BX walks through the records, SI through
;          the spawn list.
en_reset:
    push ax
    push bx
    push cx
    push si
    push di
    push es
    push ds
    pop  es                         ; ES = DS (one segment in a .COM)
    mov  di, enemy_table
    mov  cx, MAX_ENEMIES*EN_SIZE/2
    xor  ax, ax
    rep  stosw                      ; clear every record (state 0 = unused)
    mov  word [stomp_chain], 0
    mov  word [invuln], 0
    mov  byte [hurt_flag], 0
    mov  si, spawn_table
    mov  bx, enemy_table            ; BX = next free record
.next:
    mov  al, [si]                   ; type, or 0FFh = end of list
    cmp  al, 0FFh
    je   .done
    xor  ah, ah
    mov  [bx+EN_TYPE], ax       ; record: type
    mov  di, ax
    shl  di, 1                      ; word table: index = type * 2
    mov  ax, [enemy_speed+di]       ; indexed addressing
    neg  ax                         ; enemies start walking left, towards Mario
    mov  [bx+EN_VX], ax
    mov  al, [si+1]                 ; map column
    xor  ah, ah
    shl  ax, 4                      ; x = column * 16
    mov  [bx+EN_XHI], ax
    mov  word [bx+EN_Y], 144        ; row 9 * 16: standing on the ground
    mov  word [bx+EN_STATE], EN_WALK
    add  si, 2                      ; next spawn entry
    add  bx, EN_SIZE                ; next record
    jmp  .next
.done:
    pop  es
    pop  di
    pop  si
    pop  cx
    pop  bx
    pop  ax
    ret

; ================= STEP 4 of the frame: move the enemies =================

; ---------- en_update: move every enemy one frame ----------
; STEP 4: move all enemies one update.
; If Mario is on the ground the stomp chain starts over (the chain only counts stomps in ONE jump).
; Then runs en_update_one for each of the 8 records (BX = the record).   Preserves all registers.
en_update:
    push ax
    push bx
    push cx
    cmp  byte [on_ground], 0
    je   .chain_kept
    mov  word [stomp_chain], 0      ; Mario touched the ground: the stomp chain starts over
.chain_kept:
    mov  bx, enemy_table
    mov  cx, MAX_ENEMIES
.next:
    call en_update_one          ; BX = this record
    add  bx, EN_SIZE
    loop .next                  ; next record
    pop  cx
    pop  bx
    pop  ax
    ret

; ---------- en_update_one: BX = record ----------
; REGISTER CALL (BX = address of the record).  Move one enemy according to its state.
;   state 0 unused            nothing.
;   asleep                    an enemy more than 32 px outside the screen is frozen until the camera nears
;                             (screen x + 32 must lie in 0..SCREEN_W+64).
;   EN_WALK / EN_SLIDE        x += vx via move_axis (the SAME 16.16 routine Mario uses), then en_turn.
;                             A freshly kicked shell also counts its grace timer down.
;   EN_SHELL                  standing still; only counts its kick-grace timer down.
;   EN_FLAT                   squashed Goomba: counts FLAT_TIME updates, then the record is freed.
; Preserves all registers.
en_update_one:
    push ax
    push si
    mov  ax, [bx+EN_STATE]
    or   ax, ax
    jz   .done                      ; unused record
    mov  ax, [bx+EN_XHI]
    sub  ax, [camera_x]             ; screen x of the enemy
    add  ax, 32
    cmp  ax, SCREEN_W+64
    ja   .done                      ; unsigned: more than 32 px outside the screen = asleep
    mov  ax, [bx+EN_STATE]
    cmp  ax, EN_FLAT
    je   .flat
    cmp  ax, EN_SHELL
    je   .still
    cmp  ax, EN_SLIDE
    jne  .move                      ; plain walking enemy
    cmp  word [bx+EN_TIMER], 0
    je   .move
    dec  word [bx+EN_TIMER]         ; freshly kicked shell: count the grace time down
.move:
    mov  ax, [bx+EN_VX]
    lea  si, [bx+EN_XLO]            ; SI -> the x fraction word (whole pixels follow it)
    call move_axis                  ; x += vx  (16.16 add, same code as Mario)
    call en_turn                    ; wall or edge ahead? turn around
    jmp  .done
.still:
    cmp  word [bx+EN_TIMER], 0
    je   .done
    dec  word [bx+EN_TIMER]         ; the shell cannot be kicked until this reaches 0
    jmp  .done
.flat:
    dec  word [bx+EN_TIMER]         ; the squashed Goomba stays visible for a short while
    jnz  .done
    mov  word [bx+EN_STATE], EN_NONE
.done:
    pop  si
    pop  ax
    ret

; ---------- en_turn: BX = record. Reverse vx if there is a wall ahead or no floor ahead ----------
; "Ahead" = the column under the enemy's front edge (right edge if moving right, left edge if left).
; REGISTER CALL (BX = record).  Reverse vx when there is a wall ahead OR no floor ahead.
; "Ahead" = the map column under the enemy's FRONT edge (its right edge +15 when moving right, its left
; edge when moving left). Two is_solid tests in that column: the tile at its own row (wall?) and the tile
; one row below (floor?). Wall -> turn. No floor -> turn. That is why enemies never walk off ledges.
; Preserves all registers.
en_turn:
    push ax
    push dx
    push di
    mov  di, [bx+EN_XHI]            ; left edge
    cmp  word [bx+EN_VX], 0
    jl   .have_edge                 ; moving left (signed): front = left edge
    add  di, 15                     ; moving right: front = right edge
.have_edge:
    shr  di, 4                      ; DI = column of the front edge (huge if x < 0: counts as "outside")
    mov  dx, [bx+EN_Y]
    shr  dx, 4                      ; DX = row the enemy stands in
    push di
    push dx
    call is_solid                   ; wall in front?
    or   ax, ax
    jnz  .turn
    inc  dx                         ; row below
    push di
    push dx
    call is_solid                   ; floor ahead?
    or   ax, ax
    jnz  .done                      ; floor exists: keep walking
.turn:
    neg  word [bx+EN_VX]
.done:
    pop  di
    pop  dx
    pop  ax
    ret

; ================= STEP 5 of the frame: collisions =================

; ---------- en_resolve: Mario against every enemy, then sliding shells against the other enemies ----------
; STEP 5 (enemy part): Mario against every enemy, then sliding shells against the other enemies.
; Runs en_resolve_one for each record (BX = the record), then en_shell_kills once.   Preserves all registers.
en_resolve:
    push ax
    push bx
    push cx
    mov  bx, enemy_table
    mov  cx, MAX_ENEMIES
.next:
    call en_resolve_one         ; BX = this record
    add  bx, EN_SIZE
    loop .next
    call en_shell_kills         ; then shells against enemies
    pop  cx
    pop  bx
    pop  ax
    ret

; ---------- en_resolve_one: BX = record. Does Mario touch it? ----------
; REGISTER CALL (BX = record).  Does Mario touch this enemy?
; Unused and flat (squashed) enemies are harmless. Otherwise hero_hits tests Mario's hitbox against the
; enemy's hitbox (x + EN_HB_X, y, 12 wide, 16 tall). On overlap en_touch decides what it means.
; Preserves all registers.
en_resolve_one:
    push ax
    mov  ax, [bx+EN_STATE]
    or   ax, ax
    jz   .done                      ; unused
    cmp  ax, EN_FLAT
    je   .done                      ; a squashed Goomba is harmless
    mov  ax, [bx+EN_XHI]
    add  ax, EN_HB_X
    push ax                         ; x of the enemy's hitbox
    push word [bx+EN_Y]             ; y
    push EN_HB_W                    ; width
    push 16                         ; height
    call hero_hits                  ; AX = 1 if Mario's hitbox overlaps it
    or   ax, ax
    jz   .done
    call en_touch               ; overlap: kick, stomp or hurt
.done:
    pop  ax
    ret

; ---------- en_touch: BX = record that Mario is touching; decide what happens ----------
; REGISTER CALL (BX = record).  Mario overlaps this enemy: kick it, stomp it, or get hurt?
;   still shell, grace timer = 0         -> en_kick (Mario kicks it away)
;   still shell, grace timer > 0         -> nothing (it just became a shell)
;   sliding shell, grace timer > 0       -> nothing (just kicked, harmless for a moment)
;   walking enemy / sliding shell        -> hero_stomps says falling onto its top? yes: en_stomp, no: hero_hurt
; Preserves all registers.
en_touch:
    push ax
    mov  ax, [bx+EN_STATE]
    cmp  ax, EN_SHELL
    je   .still
    cmp  ax, EN_SLIDE
    jne  .check_stomp               ; walking enemy
    cmp  word [bx+EN_TIMER], 0
    jne  .done                      ; shell was just kicked: harmless for a moment
.check_stomp:                       ; walking enemy or sliding shell:
    push word [bx+EN_Y]
    call hero_stomps                ; AX = 1 if Mario is falling onto its top
    or   ax, ax
    jz   .hurt                  ; not a stomp: he is hurt
    call en_stomp               ; stomp: score, bounce, change the enemy
    jmp  .done
.hurt:
    call hero_hurt              ; side hit: raise the hurt flag
    jmp  .done
.still:
    cmp  word [bx+EN_TIMER], 0
    jne  .done                      ; just became a shell: cannot be kicked yet
    call en_kick                ; kick the still shell
.done:
    pop  ax
    ret

; ---------- en_stomp: BX = record Mario stomped ----------
; Score from the stomp-chain table, Mario bounces, the enemy changes state.
; REGISTER CALL (BX = record Mario stomped).
;   1. Score = stomp_scores[stomp_chain], so each extra stomp in one jump is worth more; the chain index
;      stops at 8 (the 8000 entry).
;   2. Mario bounces up (vy = STOMP_BOUNCE).  3. The enemy stops (vx = 0) and changes state:
;        walking Goomba -> EN_FLAT with a FLAT_TIME countdown (squashed, then removed)
;        walking Koopa / sliding shell -> EN_SHELL with a KICK_GRACE countdown (Mario is still on top of
;                                         it, so it must not be kicked for a few updates)
; Preserves all registers.
en_stomp:
    push ax
    push si
    mov  si, [stomp_chain]
    shl  si, 1                      ; word table: index = chain * 2
    push word [stomp_scores+si] ; points of this link in the chain
    call add_score              ; 32-bit score, capped at 999,999
    cmp  word [stomp_chain], 8
    jae  .chain_full                ; the table ends at 8000: stay on the last entry
    inc  word [stomp_chain]
.chain_full:
    mov  word [vy], STOMP_BOUNCE    ; Mario bounces up
    mov  word [bx+EN_VX], 0
    cmp  word [bx+EN_STATE], EN_WALK
    jne  .to_shell                  ; a sliding shell that is stomped just stops
    cmp  word [bx+EN_TYPE], TYPE_GOOMBA
    jne  .to_shell                  ; a Koopa becomes a shell
    mov  word [bx+EN_STATE], EN_FLAT
    mov  word [bx+EN_TIMER], FLAT_TIME
    jmp  .done
.to_shell:
    mov  word [bx+EN_STATE], EN_SHELL
    mov  word [bx+EN_TIMER], KICK_GRACE   ; cannot be kicked again at once (Mario is still on top of it)
.done:
    pop  si
    pop  ax
    ret

; ---------- en_kick: BX = still shell that Mario touched; send it sliding away from Mario ----------
; REGISTER CALL (BX = still shell that Mario touched).  Send it sliding AWAY from Mario.
; Compares the two centres (x+8): Mario on the left -> shell slides right (+SHELL_SPD), else left.
; The sign trick: CMP sets the flags, MOV does not change them, so the "jl" after the MOV still uses the
; CMP result. State becomes EN_SLIDE, KICK_GRACE starts, +PTS_KICK (400) points.   Preserves all registers.
en_kick:
    push ax
    push dx
    mov  ax, [bx+EN_XHI]
    add  ax, 8                      ; centre of the shell
    mov  dx, [mx_hi]
    add  dx, 8                      ; centre of Mario
    cmp  dx, ax
    mov  ax, SHELL_SPD              ; (MOV does not change the flags) Mario on the left: shell goes right
    jl   .set
    neg  ax                         ; Mario on the right: shell goes left
.set:
    mov  [bx+EN_VX], ax
    mov  word [bx+EN_STATE], EN_SLIDE
    mov  word [bx+EN_TIMER], KICK_GRACE
    push PTS_KICK               ; +400 points
    call add_score
    pop  dx
    pop  ax
    ret

; ---------- en_shell_kills: every sliding shell kills each walking enemy or still shell it overlaps ----------
; Every SLIDING shell kills each walking enemy or standing shell whose 16x16 box it overlaps (+500 each).
; Two nested loops over the table: BX = the possible killer (outer), DI = the possible victim (inner).
; A shell never hits itself (DI = BX is skipped); unused, flat and other sliding records are not victims.
; Killed enemies simply become EN_NONE. Uses rect_overlap with 16x16 boxes.   Preserves all registers.
en_shell_kills:
    push ax
    push bx
    push cx
    push dx
    push di
    mov  bx, enemy_table            ; BX = outer record (the possible killer)
    mov  cx, MAX_ENEMIES
.outer:
    cmp  word [bx+EN_STATE], EN_SLIDE
    jne  .next_outer            ; not a sliding shell: it kills nobody
    mov  di, enemy_table            ; DI = inner record (the possible victim)
    mov  dx, MAX_ENEMIES
.inner:
    cmp  di, bx
    je   .next_inner                ; a shell cannot hit itself
    mov  ax, [di+EN_STATE]
    cmp  ax, EN_WALK
    je   .test
    cmp  ax, EN_SHELL
    jne  .next_inner                ; unused, flat or sliding: not a victim
.test:
    push word [bx+EN_XHI]
    push word [bx+EN_Y]
    push 16
    push 16
    push word [di+EN_XHI]
    push word [di+EN_Y]
    push 16
    push 16
    call rect_overlap               ; AX = 1 if the two 16x16 boxes overlap
    or   ax, ax
    jz   .next_inner
    mov  word [di+EN_STATE], EN_NONE  ; victim removed
    push PTS_SHELL_KILL         ; +500 points per enemy hit
    call add_score
.next_inner:
    add  di, EN_SIZE
    dec  dx
    jnz  .inner
.next_outer:
    add  bx, EN_SIZE
    loop .outer
    pop  di
    pop  dx
    pop  cx
    pop  bx
    pop  ax
    ret

; ---------- hero_hurt: an enemy hurt Mario. Only raises a flag; health_update (Module 13) decides what it means ----------
; An enemy hurt Mario. This only RAISES hurt_flag; health_update (stats.asm) decides what it means
; (Small dies, Super shrinks). Ignored while Mario is still blinking (invuln != 0).
hero_hurt:
    cmp  word [invuln], 0
    jne  .done                      ; blinking: cannot be hurt again yet
    mov  byte [hurt_flag], 1
.done:
    ret

; ================= STEPS 9: draw the enemies =================

; ---------- en_draw: draw every active enemy into the frame buffer ----------
; STEP 9: draw every active enemy (runs en_draw_one for each of the 8 records).   Preserves all registers.
en_draw:
    push bx
    push cx
    mov  bx, enemy_table
    mov  cx, MAX_ENEMIES
.next:
    call en_draw_one            ; BX = this record
    add  bx, EN_SIZE
    loop .next
    pop  cx
    pop  bx
    ret

; ---------- en_draw_one: BX = record ----------
; REGISTER CALL (BX = record).  Draw one enemy into the frame buffer.
; Screen x = world x - camera_x; skipped when completely off screen. Picture and mirror flag by state:
;   walking Goomba  spr_goomba, mirrored on alternate 8-tick periods (bit 3 of tick) so it waddles
;   walking Koopa   spr_koopa, drawn facing right, mirrored when vx < 0
;   flat Goomba     spr_goomba_flat      shell (standing or sliding)   spr_shell
; Preserves all registers.
en_draw_one:
    push ax
    push dx
    push si
    push di
    mov  ax, [bx+EN_STATE]
    or   ax, ax
    jz   .done
    mov  dx, [bx+EN_XHI]
    sub  dx, [camera_x]             ; DX = screen x (world x - camera x)
    mov  ax, dx
    add  ax, 16
    cmp  ax, SCREEN_W+16
    jae  .done                      ; unsigned: completely off the left or right edge
    xor  si, si                     ; SI = mirror flag, normally 0
    mov  ax, [bx+EN_STATE]
    cmp  ax, EN_FLAT
    je   .flat
    cmp  ax, EN_WALK
    jne  .shell
    cmp  word [bx+EN_TYPE], TYPE_KOOPA
    je   .koopa
    mov  di, spr_goomba
    mov  si, [tick]
    shr  si, 3
    and  si, 1                      ; the Goomba flips every 8 ticks, so it looks like it waddles
    jmp  .draw
.koopa:
    mov  di, spr_koopa              ; drawn facing right
    cmp  word [bx+EN_VX], 0
    jge  .draw
    mov  si, 1                      ; walking left: mirror it
    jmp  .draw
.flat:
    mov  di, spr_goomba_flat
    jmp  .draw
.shell:
    mov  di, spr_shell
.draw:
    push di                         ; picture
    push dx                         ; screen x
    push word [bx+EN_Y]             ; y
    push 16                         ; height
    push si                         ; mirror
    call draw_sprite
.done:
    pop  di
    pop  si
    pop  dx
    pop  ax
    ret
