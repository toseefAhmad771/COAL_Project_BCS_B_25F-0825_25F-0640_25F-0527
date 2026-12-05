; blocks.asm - Module 12: interactive blocks, coins and the mushroom power-up
;
; THE WHOLE MODULE IN FIVE LINES:
;   1. The working map (level_map) is the ONLY memory of what a block is. Changing a block
;      is just set_tile; reset_map (Module 3) puts every block back on a restart.
;   2. collide_y (Module 10) only RAISES bump_flag when Mario's head hits a tile.
;      This module reads the flag, looks at the tile, and decides what it means.
;   3. ? block (coin) -> empty block, +200, coins +1.   ? block (mushroom) -> empty block,
;      a mushroom appears on top.   Brick -> broken (+50) only if Mario is Super.
;   4. Free coins (tile 11) are not solid: Mario collects them by overlapping their tile.
;   5. There is ONE mushroom record. It walks, turns at walls, falls off ledges, and gives
;      +1000 (and Small -> Super) when Mario touches it.
;
; Called from the frame loop (manual 5.13):
;   step 4  mush_update      move the mushroom
;   step 5  blocks_update    react to a head bump
;           coins_collect    free coins under Mario
;           mush_collect     mushroom touched by Mario
;   step 9  mush_draw        draw the mushroom (after the map, before the enemies and Mario)
; items_reset: call at the start of every level attempt (new game and after losing a life).

; ---------- constants local to this module ----------
PTS_COIN     equ 200         ; manual 5.4: coin
PTS_BRICK    equ 50          ; manual 5.4: brick broken by Super Mario
PTS_MUSH     equ 1000        ; manual 5.4: mushroom
COIN_LIFE    equ 100         ; 100 coins = one extra life, then the counter restarts

; ---------- the mushroom: ONE record, so plain variables (no table needed) ----------
; Position is 16.16 like Mario's (fraction word, then whole pixels) so move_axis can move it.
mush_on   dw 0               ; 1 = the mushroom exists
mush_xlo  dw 0               ; x fraction
mush_xhi  dw 0               ; x whole pixels (world)
mush_ylo  dw 0               ; y fraction
mush_yhi  dw 0               ; y whole pixels
mush_vx   dw 0               ; 8.8 signed, positive = walking right
mush_vy   dw 0               ; 8.8 signed, gravity pulls it positive (down)

; ---------- items_reset: no mushroom on the map (call on every level restart) ----------
; The map itself is restored by reset_map, so blocks and coins come back by themselves.
; Remove the mushroom (call on every level restart). Blocks and coins need nothing: reset_map brings
; them back. Input/Output : none.
items_reset:
    mov  word [mush_on], 0
    ret

; ---------- coin_get: Mario got ONE coin (from a ? block or from the map) ----------
; +200 points, coins +1, and every 100th coin gives a life and restarts the counter.
; Mario collected ONE coin (from a ? block or from the map): +200 points, coins + 1. On the 100th coin the
; counter restarts and add_life gives an extra life.   Input/Output : none.   Preserves all registers.
coin_get:
    push ax                     ; save AX (add_score and add_life are plain calls)
    push PTS_COIN
    call add_score                  ; 32-bit ADD/ADC inside
    inc  word [coins]
    cmp  word [coins], COIN_LIFE
    jb   .done                      ; fewer than 100: nothing more
    mov  word [coins], 0            ; the counter restarts ...
    call add_life                   ; ... and Mario gets his reward
.done:
    pop  ax
    ret

; ================= STEP 5: Mario's head hit something =================

; ---------- blocks_update: react to bump_flag (set by collide_y), then clear it ----------
; bump_col / bump_row = the tile Mario's head hit. We look at its code and branch.
; STEP 5: react to a head bump. collide_y raised bump_flag and left the tile's column/row in bump_col /
; bump_row. This procedure reads them, clears the flag (a bump is handled ONCE), looks at the tile code and
; decides what the bump does:
;    ? block (coin)      -> becomes T_EMPTY, coin_get (+200)
;    ? block (mushroom)  -> becomes T_EMPTY, mush_spawn puts a mushroom on top
;    brick               -> broken (becomes sky, +50) ONLY if Mario is Super (player_h = 32); Small just bumps
;    anything else       -> nothing
; Changing a block is just set_tile on the working map; that map is the only memory of block state.
; Preserves all registers.
blocks_update:
    push ax
    cmp  byte [bump_flag], 0
    je   .done                      ; no head bump this frame
    mov  byte [bump_flag], 0        ; handled: clear it so one bump is used only once
    push word [bump_col]
    push word [bump_row]
    call get_tile                   ; AX = tile code of the block that was hit
    cmp  ax, T_Q_COIN
    je   .q_coin
    cmp  ax, T_Q_MUSH
    je   .q_mush
    cmp  ax, T_BRICK
    je   .brick
    jmp  .done                      ; ground, pipe, stair, empty block ...: nothing happens

.q_coin:                            ; ? block with a coin inside
    push word [bump_col]
    push word [bump_row]
    push T_EMPTY
    call set_tile                   ; the block becomes an inactive empty block
    call coin_get
    jmp  .done

.q_mush:                            ; ? block with a mushroom inside
    push word [bump_col]
    push word [bump_row]
    push T_EMPTY
    call set_tile
    call mush_spawn
    jmp  .done

.brick:
    cmp  word [player_h], 32
    jne  .done                      ; Small Mario only bumps it: the brick stays intact
    push word [bump_col]
    push word [bump_row]
    push T_SKY
    call set_tile                   ; Super Mario breaks it: the tile disappears
    push PTS_BRICK
    call add_score
.done:
    pop  ax
    ret

; ---------- coins_collect: collect every free coin that Mario's hitbox touches ----------
; The hitbox covers a block of map cells. Visit each cell: if it is a coin, remove it
; and count it. Checking all the cells (not one point) means a fast run cannot skip a coin.
;   SI/DI = first/last column   BX/DX = first/last row   CX = column being tested
; Collect every free coin (tile 11) that Mario's hitbox touches.   Input/Output : none.   Preserves all registers.
; Visits EVERY map cell the hitbox covers (columns SI..DI, rows BX..DX), not a single point, so a fast
; run cannot skip a coin. A coin cell becomes sky and coin_get is called.
; get_tile / set_tile / coin_get all preserve BX, CX and DX, so the loop counters survive the calls.
coins_collect:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov  ax, [mx_hi]
    add  ax, HB_LEFT
    shr  ax, 4
    mov  si, ax                     ; SI = column of the hitbox's left edge
    mov  ax, [mx_hi]
    add  ax, HB_RIGHT
    shr  ax, 4
    mov  di, ax                     ; DI = column of the hitbox's right edge
    mov  bx, [my_hi]
    or   bx, bx
    jns  .top_ok
    xor  bx, bx                     ; head above the picture (negative y): start at row 0
.top_ok:
    shr  bx, 4                      ; BX = row of Mario's head
    mov  dx, [my_hi]
    add  dx, [player_h]
    dec  dx
    shr  dx, 4                      ; DX = row of Mario's feet
.row:
    mov  cx, si                     ; start again at the left column
.col:
    push cx
    push bx
    call get_tile                   ; AX = tile code (get_tile keeps BX, CX, DX safe)
    cmp  ax, T_COIN
    jne  .next
    push cx
    push bx
    push T_SKY
    call set_tile                   ; the coin disappears from the working map
    call coin_get               ; +200, coins + 1, maybe a life
.next:
    inc  cx
    cmp  cx, di
    jbe  .col                       ; more columns in this row
    inc  bx
    cmp  bx, dx
    jbe  .row                       ; more rows
    pop  di
    pop  si
    pop  dx
    pop  cx
    pop  bx
    pop  ax
    ret

; ================= THE MUSHROOM =================

; ---------- mush_spawn: put the mushroom on top of the block that was just hit ----------
; If an older mushroom still exists it is simply replaced (the new block must not be wasted).
; Put the mushroom on top of the block that was just hit: x = bump column * 16, y = (bump row - 1) * 16.
; It starts walking RIGHT (+MUSHROOM_SPD) with no vertical speed. Spawning again simply replaces an
; older mushroom. Input : bump_col, bump_row.   Preserves all registers.
mush_spawn:
    push ax
    mov  ax, [bump_col]
    shl  ax, 4                      ; x = column * 16
    mov  [mush_xhi], ax
    mov  word [mush_xlo], 0
    mov  ax, [bump_row]
    dec  ax                         ; the tile above the block
    shl  ax, 4                      ; y = row * 16: it sits right on top of the block
    mov  [mush_yhi], ax
    mov  word [mush_ylo], 0
    mov  word [mush_vx], MUSHROOM_SPD   ; walks right, away from the wall of blocks
    mov  word [mush_vy], 0
    mov  word [mush_on], 1
    pop  ax
    ret

; ---------- mush_update: STEP 4 - walk, turn at walls, fall, land ----------
; STEP 4: move the mushroom.   Input/Output : none (uses the mush_* variables).   Preserves all registers.
; Order: move X (move_axis), turn at walls (mush_wall); add gravity (capped at MAX_FALL), move Y,
; land on solid ground (mush_floor). Unlike enemies a mushroom FALLS off ledges.
; It disappears if it falls below the picture (a pit) or ends up completely left of the screen.
mush_update:
    push ax
    push bx
    push si
    cmp  word [mush_on], 0
    je   .done                  ; no mushroom exists

    mov  ax, [mush_vx]
    mov  si, mush_xlo
    call move_axis                  ; x += vx  (16.16 add, the same code as Mario and the enemies)
    call mush_wall                  ; wall ahead? turn around

    add  word [mush_vy], GRAVITY    ; unlike enemies, a mushroom FALLS off ledges
    cmp  word [mush_vy], MAX_FALL
    jle  .fall_ok
    mov  word [mush_vy], MAX_FALL   ; terminal velocity
.fall_ok:
    mov  ax, [mush_vy]
    mov  si, mush_ylo
    call move_axis                  ; y += vy
    call mush_floor                 ; solid ground under the feet? land on it

    cmp  word [mush_yhi], PLAY_H
    jge  .gone                      ; fell below the picture (into a pit): signed compare
    mov  ax, [mush_xhi]
    sub  ax, [camera_x]             ; screen x
    cmp  ax, -16
    jl   .gone                      ; completely left of the screen: it can never come back
    jmp  .done
.gone:
    mov  word [mush_on], 0
.done:
    pop  si
    pop  bx
    pop  ax
    ret

; ---------- mush_wall: reverse mush_vx if the tile in front of the mushroom is solid ----------
; "In front" = the column of its front edge (right edge if moving right, left edge if left),
; in the row of its middle (so it also works in mid-air).
; Reverse mush_vx if the tile in FRONT of the mushroom is solid.
; Front = its right edge (+15) when moving right, its left edge when moving left; row = the middle of its
; body (y + 8), so it also works while it is falling.   Preserves all registers.
mush_wall:
    push ax
    push bx
    mov  bx, [mush_xhi]             ; left edge
    cmp  word [mush_vx], 0
    jl   .have_edge                 ; moving left (signed): the front is the left edge
    add  bx, 15                     ; moving right: the front is the right edge
.have_edge:
    shr  bx, 4                      ; BX = column in front
    mov  ax, [mush_yhi]
    add  ax, 8
    shr  ax, 4                      ; AX = row of the middle of its body
    push bx                         ; col
    push ax                         ; row
    call is_solid                   ; AX = 1 if solid
    or   ax, ax
    jz   .done                  ; not solid: keep walking
    neg  word [mush_vx]             ; wall: walk the other way
.done:
    pop  bx
    pop  ax
    ret

; ---------- mush_floor: if the tile under the mushroom's feet is solid, stand on it ----------
; It looks under the CENTRE of the mushroom: when its centre passes the ledge edge, it falls.
; If the tile under the mushroom's feet is solid, stand on it (y = tile top - 16, vy = 0).
; Looks under the CENTRE of the mushroom (x + 8): when its centre passes the ledge edge, it starts to fall.
; Preserves all registers.
mush_floor:
    push ax
    push bx
    push cx
    mov  bx, [mush_xhi]
    add  bx, 8
    shr  bx, 4                      ; BX = column under its centre
    mov  cx, [mush_yhi]
    add  cx, 15                     ; its bottom pixel
    shr  cx, 4                      ; CX = row containing its bottom pixel
    push bx                         ; col
    push cx                         ; row
    call is_solid
    or   ax, ax
    jz   .done                      ; air below: keep falling
    shl  cx, 4                      ; row * 16 = top of that solid tile
    sub  cx, 16                     ; its feet exactly on that top
    mov  [mush_yhi], cx
    mov  word [mush_ylo], 0
    mov  word [mush_vy], 0
.done:
    pop  cx
    pop  bx
    pop  ax
    ret

; ---------- mush_collect: STEP 5 - did Mario touch the mushroom? ----------
; +1000 points. A Small Mario becomes Super: taller, the head goes up and the feet stay.
; (A Super Mario just gets the points.)
; STEP 5: did Mario touch the mushroom?   Input/Output : none.   Preserves all registers.
; Overlap uses hero_hits against the mushroom's 16x16 box. When touched: +1000 points and, if he is Small,
; he becomes Super (player_h = 32) with my_hi -= 16 so his feet stay put.
; ROOM CHECK: growing adds 16 pixels above his head. If any tile there is solid he cannot grow yet, so the
; mushroom is left in place and picked up later when there is room.
mush_collect:
    push ax
    push bx
    push cx
    push dx
    cmp  word [mush_on], 0
    je   .done                  ; no mushroom on the map
    push word [mush_xhi]            ; x
    push word [mush_yhi]            ; y
    push 16                         ; width
    push 16                         ; height
    call hero_hits                  ; AX = 1 if Mario's hitbox overlaps the mushroom
    or   ax, ax
    jz   .done                  ; not touching it
    ; Room check: growing adds 16 pixels above his head. If a solid tile is there, he cannot grow
    ; yet, so the mushroom is left where it is and is picked up once there is room.
    cmp  word [player_h], 16
    jne  .take                      ; already Super: nothing grows, no check needed
    mov  bx, [my_hi]
    sub  bx, 16                     ; top pixel row of the taller body
    js   .take                      ; above the picture: nothing solid up there
    shr  bx, 4                      ; BX = tile row just above his head
    mov  cx, [mx_hi]
    add  cx, HB_LEFT
    shr  cx, 4                      ; CX = left column of his body
    mov  dx, [mx_hi]
    add  dx, HB_RIGHT
    shr  dx, 4                      ; DX = right column
.room:
    push cx
    push bx
    call is_solid                   ; AX = 1 if that tile is solid
    or   ax, ax
    jnz  .done                      ; no room: leave the mushroom alone
    inc  cx
    cmp  cx, dx
    jbe  .room
.take:
    mov  word [mush_on], 0          ; picked up
    push PTS_MUSH
    call add_score
    cmp  word [player_h], 16
    jne  .done                      ; already Super: points only
    mov  word [player_h], 32        ; Small -> Super
    sub  word [my_hi], 16           ; keep the feet where they were
.done:
    pop  dx
    pop  cx
    pop  bx
    pop  ax
    ret

; ---------- mush_draw: STEP 9 - world position -> screen position, then draw ----------
; STEP 9: draw the mushroom at its screen position (world x - camera_x), skipped when off screen.
; Drawn after the map and before the enemies and Mario.   Preserves all registers.
mush_draw:
    push ax
    cmp  word [mush_on], 0
    je   .done                  ; no mushroom exists
    mov  ax, [mush_xhi]
    sub  ax, [camera_x]             ; screen x = world x - camera x
    add  ax, 16
    cmp  ax, SCREEN_W+16
    jae  .done                      ; unsigned: completely off the left or right edge
    sub  ax, 16                     ; back to the screen x
    push spr_mushroom               ; picture
    push ax                         ; x
    push word [mush_yhi]            ; y
    push 16                         ; height
    push 0                          ; not mirrored
    call draw_sprite
.done:
    pop  ax
    ret
