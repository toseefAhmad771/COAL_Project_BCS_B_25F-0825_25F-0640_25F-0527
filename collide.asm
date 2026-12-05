; collide.asm - Module 10: collision detection
;
; Mario's hitbox is 12 pixels wide (picture x + 2 ... x + 13) and player_h tall.
; Solid tiles are codes 1 to 10 (ground, brick, ? blocks, empty block, pipes, stairs).
; Tile collision is done one axis at a time: move sideways and fix any overlap, then
; move up/down and fix any overlap. Speeds are under 5 pixels per update, far less than
; a 16-pixel tile, so Mario can never jump over a wall by moving too fast.

; HEAD-BUMP MAILBOX: collide_y fills these in when Mario's head hits a solid tile while moving up;
; blocks_update (blocks.asm) reads them, reacts, and clears bump_flag. This keeps the physics code
; (Module 10) separate from what a block DOES (Module 12).
bump_flag db 0              ; 1 = Mario's head hit a tile from below (Module 12 reacts, then clears it)
bump_col  dw 0              ; map column of that tile
bump_row  dw 0              ; map row of that tile

; ---------- is_solid(col, row) -> AX = 1 if that map tile is solid, else 0 ----------
; Outside the map get_tile answers sky, so pits and the space above the level are not solid.
; Is the tile at (col,row) solid?
; Stack  : push col, push row, call  ->  row [bp+4], col [bp+6]   (RET 4)
; Output : AX = 1 if solid, 0 if not.
; Solid codes are 1..10 (ground, brick, ? blocks, empty block, pipes, stairs). Trick: DEC turns 1..10 into
; 0..9 and turns sky (0) into 65535, so ONE unsigned compare "above 9" rejects sky, coin (11), flag (12).
; Outside the map get_tile says sky, so pits are not solid.
; Preserves everything except AX.
is_solid:
    push bp
    mov  bp, sp
    push word [bp+6]                ; col
    push word [bp+4]                ; row
    call get_tile                   ; AX = tile code
    dec  ax                         ; codes 1..10 become 0..9
    cmp  ax, 9
    ja   .no                        ; unsigned: sky (0 becomes 65535), coin (11) and flag (12) are not solid
    mov  ax, 1
    jmp  .done
.no:
    xor  ax, ax
.done:
    pop  bp
    ret  4

; ---------- collide_x: after moving sideways, push Mario out of any wall ----------
; After Mario moved sideways, push him out of any wall he now overlaps.
; Input  : none (uses mx_hi, my_hi, player_h, vx).   Output : may change mx_hi/mx_lo/vx.   Preserves all registers.
; Method : find the rows his hitbox covers (SI = top row, DI = bottom row) and the column of the FRONT edge
;          (right edge x+13 if moving right, left edge x+2 if moving left). Test that column in every one of
;          those rows. If any tile is solid, snap Mario flush against it:
;            moving right:  x = column*16 - (HB_RIGHT+1)      (hitbox right edge touches the wall's left side)
;            moving left :  x = (column+1)*16 - HB_LEFT       (hitbox left edge touches the wall's right side)
;          then clear the fraction and vx so he stops dead.
; Speeds are far below 16 px per update, so a one-column test is enough (he cannot tunnel through a wall).
collide_x:
    push ax
    push bx
    push cx
    push si
    push di
    mov  ax, [vx]
    or   ax, ax
    jz   .done                      ; not moving sideways: nothing to fix
    mov  si, [my_hi]
    shr  si, 4                      ; SI = top row the hitbox touches
    mov  di, [my_hi]
    add  di, [player_h]
    dec  di
    shr  di, 4                      ; DI = bottom row the hitbox touches
    mov  bx, [mx_hi]
    test ax, ax                 ; sign of vx
    js   .left                  ; negative = moving left
    add  bx, HB_RIGHT
    shr  bx, 4                      ; BX = column of the hitbox's right edge
    mov  cx, si                 ; CX = row being tested, start at the top
.right_loop:
    push bx                     ; argument 1: column of the front edge
    push cx                     ; argument 2: row
    call is_solid               ; AX = 1 if that tile is solid
    or   ax, ax
    jnz  .hit_right
    inc  cx                     ; next row down
    cmp  cx, di
    jbe  .right_loop            ; more rows to test
    jmp  .done
.hit_right:
    mov  ax, bx
    shl  ax, 4
    sub  ax, HB_RIGHT+1             ; right edge exactly against the wall's left side
    jmp  .stop
.left:
    add  bx, HB_LEFT
    shr  bx, 4                      ; BX = column of the hitbox's left edge
    mov  cx, si                 ; CX = row being tested, start at the top
.left_loop:
    push bx                     ; argument 1: column of the front edge
    push cx                     ; argument 2: row
    call is_solid               ; AX = 1 if that tile is solid
    or   ax, ax
    jnz  .hit_left
    inc  cx                     ; next row down
    cmp  cx, di
    jbe  .left_loop             ; more rows to test
    jmp  .done
.hit_left:
    mov  ax, bx
    inc  ax
    shl  ax, 4
    sub  ax, HB_LEFT                ; left edge exactly against the wall's right side
.stop:
    mov  [mx_hi], ax
    mov  word [mx_lo], 0
    mov  word [vx], 0
.done:
    pop  di
    pop  si
    pop  cx
    pop  bx
    pop  ax
    ret

; ---------- collide_y: after moving up or down, land on the floor or bump the ceiling ----------
; After Mario moved up or down, land on a floor or bump a ceiling.
; Input  : none (uses vy, positions, player_h).   Output : may change my_hi/my_lo/vy, bump_*.
; Preserves all registers.
; Method : the hitbox covers columns SI..DI (x+2 .. x+13).
;   MOVING DOWN : test the row holding his bottom pixel. A solid tile = LAND: y = row*16 - height, so his
;                 feet are exactly on top of the tile.
;   MOVING UP   : test the row holding his top pixel. A solid tile = BUMP: y = (row+1)*16 puts his head just
;                 under the tile. If he straddles two blocks, the one under the middle of his body (x+8) wins.
;                 The tile is reported through bump_flag / bump_col / bump_row.
;   Either way vy and the y fraction are cleared.
collide_y:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov  ax, [vy]
    or   ax, ax
    jnz  .moving                    ; (a short jump cannot reach .done from here, so jump over a long one)
    jmp  .done                      ; not moving up or down: nothing to fix
.moving:
    mov  si, [mx_hi]
    add  si, HB_LEFT
    shr  si, 4                      ; SI = left column of the hitbox
    mov  di, [mx_hi]
    add  di, HB_RIGHT
    shr  di, 4                      ; DI = right column
    test ax, ax
    js   .up                    ; negative = moving up
    mov  bx, [my_hi]                ; --- moving down: look at the row of Mario's feet
    add  bx, [player_h]
    dec  bx
    shr  bx, 4                      ; BX = row containing his bottom pixel
    mov  cx, si                 ; CX = column being tested, start at the left
.down_loop:
    push cx                     ; argument 1: column
    push bx                     ; argument 2: row of his feet
    call is_solid               ; AX = 1 if solid
    or   ax, ax
    jnz  .land                  ; solid under the feet: land on it
    inc  cx
    cmp  cx, di
    jbe  .down_loop
    jmp  .done
.land:
    mov  ax, bx
    shl  ax, 4
    sub  ax, [player_h]             ; y = row * 16 - height: feet exactly on top of the tile
    mov  [my_hi], ax            ; snap: feet exactly on top of the tile
    jmp  .stop
.up:
    mov  bx, [my_hi]                ; --- moving up: look at the row of Mario's head
    shr  bx, 4                      ; BX = row containing his top pixel
    mov  cx, si                 ; CX = column being tested, start at the left
.up_loop:
    push cx                     ; argument 1: column
    push bx                     ; argument 2: row of his head
    call is_solid               ; AX = 1 if solid
    or   ax, ax
    jnz  .bump                  ; solid above the head: bump it
    inc  cx
    cmp  cx, di
    jbe  .up_loop
    jmp  .done
.bump:                              ; CX = a solid column in that row
    mov  dx, [mx_hi]
    add  dx, 8
    shr  dx, 4                      ; DX = column under the middle of Mario
    push dx                     ; is the tile under the middle of his body solid?
    push bx                     ; same row
    call is_solid               ; if yes that is the block he really hit
    or   ax, ax
    jz   .use_cx                ; not solid: keep the column found by the loop
    mov  cx, dx                     ; the middle column is solid: that is the block he hit
.use_cx:
    mov  [bump_col], cx         ; report which tile was hit ...
    mov  [bump_row], bx         ; ... to blocks_update
    mov  byte [bump_flag], 1    ; raise the mailbox flag
    mov  ax, bx
    inc  ax
    shl  ax, 4                      ; y = (row + 1) * 16: head just under the tile
    mov  [my_hi], ax            ; snap: head just under the tile
.stop:
    mov  word [my_lo], 0        ; drop the y fraction
    mov  word [vy], 0           ; stop vertical motion
.done:
    pop  di
    pop  si
    pop  dx
    pop  cx
    pop  bx
    pop  ax
    ret

; ---------- ground_probe: is Mario standing on something? (sets on_ground) ----------
; Looks at the row just below his feet. Needed because gravity moves him less than one pixel
; per update while standing, so the move-and-fix step alone would only notice the floor now and then.
; Set on_ground = 1 if something solid lies directly under Mario's feet.
; Why it exists: while standing, gravity only moves him a fraction of a pixel per update, so the
; move-and-fix step in collide_y would only notice the floor now and then. This probe looks at the row
; just below his feet every update, so on_ground is stable (needed for jumping and for ending the stomp chain).
; Rising (vy < 0) can never be standing. If standing: clear vy and the y fraction.
; Input/Output : none (sets on_ground, vy, my_lo).   Preserves all registers.
ground_probe:
    push ax
    push bx
    push cx
    push si
    push di
    mov  byte [on_ground], 0    ; assume airborne until proven otherwise
    cmp  word [vy], 0
    jl   .done                      ; rising (signed): cannot be standing
    mov  si, [mx_hi]
    add  si, HB_LEFT
    shr  si, 4
    mov  di, [mx_hi]
    add  di, HB_RIGHT
    shr  di, 4
    mov  bx, [my_hi]
    add  bx, [player_h]
    shr  bx, 4                      ; BX = row just below the feet
    mov  cx, si
.loop:
    push cx
    push bx
    call is_solid
    or   ax, ax
    jnz  .stand                 ; solid tile right under his feet
    inc  cx
    cmp  cx, di
    jbe  .loop
    jmp  .done
.stand:
    mov  byte [on_ground], 1
    mov  word [vy], 0               ; standing: no vertical speed left over
    mov  word [my_lo], 0
.done:
    pop  di
    pop  si
    pop  cx
    pop  bx
    pop  ax
    ret

; ---------- rect_overlap(x1, y1, w1, h1, x2, y2, w2, h2) -> AX = 1 if the rectangles overlap ----------
; They overlap when neither is completely to one side of, above or below the other.
; Do two axis-aligned rectangles overlap?  Used for Mario-vs-enemy and shell-vs-enemy tests.
; Stack  : push x1, y1, w1, h1, x2, y2, w2, h2, call   (RET 16 = 8 words)
;          h2 [bp+4], w2 [bp+6], y2 [bp+8], x2 [bp+10], h1 [bp+12], w1 [bp+14], y1 [bp+16], x1 [bp+18]
; Output : AX = 1 if they overlap, 0 if not.
; Logic  : they do NOT overlap if one lies completely left of, right of, above or below the other. Four
;          tests, each a signed compare of one edge with the opposite edge:
;            x1 >= x2+w2   x2 >= x1+w1   y1 >= y2+h2   y2 >= y1+h1      -> any true = no overlap
;          Touching edges (equal) do not count as overlap.
; Preserves everything except AX.
rect_overlap:
    push bp
    mov  bp, sp
    push bx
    mov  ax, [bp+18]                ; x1
    mov  bx, [bp+10]
    add  bx, [bp+6]                 ; x2 + w2
    cmp  ax, bx
    jge  .no                        ; rectangle 1 starts at or right of rectangle 2's right edge
    mov  ax, [bp+10]                ; x2
    mov  bx, [bp+18]
    add  bx, [bp+14]                ; x1 + w1
    cmp  ax, bx
    jge  .no
    mov  ax, [bp+16]                ; y1
    mov  bx, [bp+8]
    add  bx, [bp+4]                 ; y2 + h2
    cmp  ax, bx
    jge  .no
    mov  ax, [bp+8]                 ; y2
    mov  bx, [bp+16]
    add  bx, [bp+12]                ; y1 + h1
    cmp  ax, bx
    jge  .no
    mov  ax, 1
    jmp  .done
.no:
    xor  ax, ax
.done:
    pop  bx
    pop  bp
    ret  16

; ---------- hero_hits(x, y, w, h) -> AX = 1 if Mario's hitbox overlaps that rectangle ----------
; Does Mario's hitbox overlap the rectangle (x, y, w, h)?
; Stack  : push x, y, w, h, call  ->  h [bp+4], w [bp+6], y [bp+8], x [bp+10]   (RET 8)
; Output : AX = 1 or 0.
; Mario's hitbox: x = mx_hi + HB_LEFT, y = my_hi, width HB_W (12), height player_h. Builds the 8 arguments
; for rect_overlap on the stack. Preserves everything except AX.
hero_hits:
    push bp
    mov  bp, sp
    mov  ax, [mx_hi]
    add  ax, HB_LEFT
    push ax                         ; x1
    push word [my_hi]               ; y1
    push HB_W                       ; w1
    push word [player_h]            ; h1
    push word [bp+10]               ; x2
    push word [bp+8]                ; y2
    push word [bp+6]                ; w2
    push word [bp+4]                ; h2
    call rect_overlap
    pop  bp
    ret  8

; ---------- hero_stomps(enemy_top_y) -> AX = 1 if Mario is falling onto that enemy from above ----------
; Falling, and his feet are no more than STOMP_MARGIN pixels below the enemy's top.
; Anything else that overlaps is a side hit.
; Is Mario landing on top of an enemy (a stomp) rather than touching its side?
; Stack  : push enemy_top_y, call  ->  enemy_top_y [bp+4]   (RET 2)
; Output : AX = 1 for a stomp. Both must be true: he is FALLING (vy > 0) and his feet are at most
;          STOMP_MARGIN (8) pixels below the enemy's top edge. Any other overlap is a side hit (damage).
; Preserves everything except AX.
hero_stomps:
    push bp
    mov  bp, sp
    push bx
    xor  ax, ax                 ; default answer: not a stomp
    cmp  word [vy], 0
    jle  .done                      ; not falling (signed)
    mov  bx, [my_hi]
    add  bx, [player_h]             ; Mario's feet
    sub  bx, [bp+4]                 ; how far they are below the enemy's top
    cmp  bx, STOMP_MARGIN
    jg   .done
    mov  ax, 1
.done:
    pop  bx
    pop  bp
    ret  2
