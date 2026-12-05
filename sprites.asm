; sprites.asm - Module 4: artwork and sprite drawing
;
; A picture is stored as raw bytes, one byte per pixel (a colour number),
; 16 bytes per row, rows one after another. Colour 0 means 'transparent'.
; Every sprite is 16 pixels wide; height is 16 (or 32 for Super Mario).
; The text on the right of each row is the picture in letters:
; Tile pictures have no transparent pixels: they are always drawn on sky, so 's' (sky colour) fills the gaps.
; Characters keep colour 0 = transparent.
;   . transparent  s sky  r red  b brown  k skin  g green  y yellow  w white  u blue  o orange
;   d brick red  a gray  B dark brown  G dark green  L light green  D dark gray

; ---------- draw_sprite(picture, x, y, height, mirror) ----------
;   picture = address of the bytes   x, y = screen position (may be negative / off screen)
;   height  = 16 or 32 rows          mirror = 0 normal, 1 flipped left-right
;   Pixels with colour 0 are skipped. Anything outside the screen is skipped.
; Draw one picture (with transparency, mirroring and clipping) into the surface named by draw_seg.
; Stack  : push picture, x, y, height, mirror, call
;          mirror [bp+4], height [bp+6], y [bp+8], x [bp+10], picture [bp+12]    (RET 10)
; Method : one pass of .row per picture row:
;            1. if the row's y is outside 0..191 skip the row (unsigned compare also catches negative y),
;            2. DI = y * 320 + x  (y*320 is computed as y*256 + y*64 with two shifts, cheaper than MUL),
;            3. SI = start of the picture row. If mirrored, start at the row's LAST byte (+15) and set the
;               direction flag so LODSB walks backwards: that flips the picture left-to-right for free,
;            4. copy 16 pixels, skipping colour 0 (transparent).
;          Two pixel loops: .px_fast when x is fully on screen (no per-pixel edge test), .px when the sprite is
;          partly off the left/right edge (every pixel is tested against SCREEN_W).
; Note   : the routine uses its own argument slots as working variables ([bp+12] += 16 moves to the next
;          picture row, [bp+8] and [bp+6] count y and rows left). That is fine because RET 10 discards them.
; Preserves all registers; the direction flag is cleared again at the end.
draw_sprite:
    push bp
    mov  bp, sp
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push es
    mov  es, [draw_seg]
    cmp  word [bp+6], 0
    je   .done                  ; height 0: nothing to draw
.row:
    mov  dx, [bp+8]             ; DX = screen y of this row
    cmp  dx, PLAY_H
    jae  .next_row              ; row above or below the picture area (unsigned: catches negative)
    mov  di, dx
    shl  di, 8
    shl  dx, 6
    add  di, dx                 ; DI = y * 320
    mov  bx, [bp+10]            ; BX = screen x of the leftmost pixel
    add  di, bx                 ; DI = video offset of that pixel
    mov  si, [bp+12]            ; SI = this row of the picture
    cld                         ; normal: read the picture left to right
    cmp  word [bp+4], 0
    je   .start
    add  si, 15                 ; mirrored: start at the right end of the row ...
    std                         ; ... and read backwards
.start:
    mov  cx, 16                 ; 16 pixels per row
    cmp  bx, SCREEN_W-16
    ja   .px                    ; partly off the left or right edge: use the careful loop
.px_fast:                       ; fully on screen: no per-pixel edge test needed
    lodsb                       ; AL = next picture pixel (SI moves +1, or -1 when mirrored)
    or   al, al                 ; ZF = 1 if the pixel is colour 0 (transparent)
    jz   .fast_skip             ; colour 0 = transparent
    mov  [es:di], al            ; plot the pixel
.fast_skip:
    inc  di                     ; next screen byte
    loop .px_fast               ; CX = pixels left in this row
    jmp  .next_row              ; row finished
.px:
    lodsb                       ; AL = next picture pixel, SI moves by +1 or -1
    or   al, al
    jz   .skip_px               ; colour 0 = transparent
    cmp  bx, SCREEN_W
    jae  .skip_px               ; this pixel is off the left or right edge
    mov  [es:di], al            ; draw it
.skip_px:
    inc  bx                     ; next screen x
    inc  di                     ; next video byte
    loop .px
.next_row:
    add  word [bp+12], 16       ; picture: next row
    inc  word [bp+8]            ; screen: next y
    dec  word [bp+6]            ; one row fewer to do
    jnz  .row
.done:
    cld                         ; leave the direction flag the way everyone expects
    pop  es
    pop  di
    pop  si
    pop  dx
    pop  cx
    pop  bx
    pop  ax
    pop  bp
    ret  10

; tile code -> picture address (index = code * 2, because each entry is a word)
; Lookup table: tile code -> address of its picture. Each entry is a WORD, so the index is code * 2
; (draw_tile does "shl bx,1" then "mov si,[tile_art+bx]"). Entry 0 (sky) has no picture and is never read.
; Tile codes 3 and 4 (? block with coin / with mushroom) look identical, so they share spr_qblock.
tile_art:
    dw 0                ; 0  sky: nothing to draw
    dw spr_ground               ; 1  ground
    dw spr_brick                ; 2  brick
    dw spr_qblock               ; 3  ? block (coin)
    dw spr_qblock               ; 4  ? block (mushroom): same picture
    dw spr_empty                ; 5  used / empty block
    dw spr_pipe_tl              ; 6  pipe top-left
    dw spr_pipe_tr              ; 7  pipe top-right
    dw spr_pipe_bl              ; 8  pipe body-left
    dw spr_pipe_br              ; 9  pipe body-right
    dw spr_stair                ; 10 stair block
    dw spr_coin                 ; 11 free coin
    dw spr_flag                 ; 12 flag pole

; tile: ground
; TILE PICTURES (codes 1-12): each is 16 rows x 16 bytes = 256 bytes. They contain NO transparent pixels
; (draw_tile copies them with REP MOVSW), so any "gap" is painted with the sky colour.
spr_ground:
    db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12   ; BBBBBBBBBBBBBBBB
    db 12, 3, 3, 3, 3, 3, 3, 3,12, 3, 3, 3, 3, 3, 3, 3   ; BbbbbbbbBbbbbbbb
    db 12, 3, 3, 3, 3, 3, 3, 3,12, 3, 3, 3, 3, 3, 3, 3   ; BbbbbbbbBbbbbbbb
    db 12, 3, 3, 3, 3, 3, 3, 3,12, 3, 3, 3, 3, 3, 3, 3   ; BbbbbbbbBbbbbbbb
    db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12   ; BBBBBBBBBBBBBBBB
    db  3, 3, 3, 3,12, 3, 3, 3, 3, 3, 3, 3,12, 3, 3, 3   ; bbbbBbbbbbbbBbbb
    db  3, 3, 3, 3,12, 3, 3, 3, 3, 3, 3, 3,12, 3, 3, 3   ; bbbbBbbbbbbbBbbb
    db  3, 3, 3, 3,12, 3, 3, 3, 3, 3, 3, 3,12, 3, 3, 3   ; bbbbBbbbbbbbBbbb
    db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12   ; BBBBBBBBBBBBBBBB
    db 12, 3, 3, 3, 3, 3, 3, 3,12, 3, 3, 3, 3, 3, 3, 3   ; BbbbbbbbBbbbbbbb
    db 12, 3, 3, 3, 3, 3, 3, 3,12, 3, 3, 3, 3, 3, 3, 3   ; BbbbbbbbBbbbbbbb
    db 12, 3, 3, 3, 3, 3, 3, 3,12, 3, 3, 3, 3, 3, 3, 3   ; BbbbbbbbBbbbbbbb
    db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12   ; BBBBBBBBBBBBBBBB
    db  3, 3, 3, 3,12, 3, 3, 3, 3, 3, 3, 3,12, 3, 3, 3   ; bbbbBbbbbbbbBbbb
    db  3, 3, 3, 3,12, 3, 3, 3, 3, 3, 3, 3,12, 3, 3, 3   ; bbbbBbbbbbbbBbbb
    db  3, 3, 3, 3,12, 3, 3, 3, 3, 3, 3, 3,12, 3, 3, 3   ; bbbbBbbbbbbbBbbb

; tile: brick
spr_brick:
    db 10,10,10,10,10,10,10,11,10,10,10,10,10,10,10,11   ; dddddddaddddddda
    db 10,10,10,10,10,10,10,11,10,10,10,10,10,10,10,11   ; dddddddaddddddda
    db 10,10,10,10,10,10,10,11,10,10,10,10,10,10,10,11   ; dddddddaddddddda
    db 11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11   ; aaaaaaaaaaaaaaaa
    db 10,10,10,11,10,10,10,10,10,10,10,10,11,10,10,10   ; dddaddddddddaddd
    db 10,10,10,11,10,10,10,10,10,10,10,10,11,10,10,10   ; dddaddddddddaddd
    db 10,10,10,11,10,10,10,10,10,10,10,10,11,10,10,10   ; dddaddddddddaddd
    db 11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11   ; aaaaaaaaaaaaaaaa
    db 10,10,10,10,10,10,10,11,10,10,10,10,10,10,10,11   ; dddddddaddddddda
    db 10,10,10,10,10,10,10,11,10,10,10,10,10,10,10,11   ; dddddddaddddddda
    db 10,10,10,10,10,10,10,11,10,10,10,10,10,10,10,11   ; dddddddaddddddda
    db 11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11   ; aaaaaaaaaaaaaaaa
    db 10,10,10,11,10,10,10,10,10,10,10,10,11,10,10,10   ; dddaddddddddaddd
    db 10,10,10,11,10,10,10,10,10,10,10,10,11,10,10,10   ; dddaddddddddaddd
    db 10,10,10,11,10,10,10,10,10,10,10,10,11,10,10,10   ; dddaddddddddaddd
    db 11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11   ; aaaaaaaaaaaaaaaa

; tile: ? block
spr_qblock:
    db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12   ; BBBBBBBBBBBBBBBB
    db 12, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9,12   ; BooooooooooooooB
    db 12, 9, 6, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 6, 9,12   ; BoyooooooooooyoB
    db 12, 9, 9, 9, 9, 9, 6, 6, 6, 6, 9, 9, 9, 9, 9,12   ; BoooooyyyyoooooB
    db 12, 9, 9, 9, 9, 6, 6, 9, 9, 6, 6, 9, 9, 9, 9,12   ; BooooyyooyyooooB
    db 12, 9, 9, 9, 9, 6, 6, 9, 9, 6, 6, 9, 9, 9, 9,12   ; BooooyyooyyooooB
    db 12, 9, 9, 9, 9, 9, 9, 9, 9, 6, 6, 9, 9, 9, 9,12   ; BooooooooyyooooB
    db 12, 9, 9, 9, 9, 9, 9, 9, 6, 6, 9, 9, 9, 9, 9,12   ; BoooooooyyoooooB
    db 12, 9, 9, 9, 9, 9, 9, 6, 6, 9, 9, 9, 9, 9, 9,12   ; BooooooyyooooooB
    db 12, 9, 9, 9, 9, 9, 9, 6, 6, 9, 9, 9, 9, 9, 9,12   ; BooooooyyooooooB
    db 12, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9,12   ; BooooooooooooooB
    db 12, 9, 9, 9, 9, 9, 9, 6, 6, 9, 9, 9, 9, 9, 9,12   ; BooooooyyooooooB
    db 12, 9, 9, 9, 9, 9, 9, 6, 6, 9, 9, 9, 9, 9, 9,12   ; BooooooyyooooooB
    db 12, 9, 6, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 6, 9,12   ; BoyooooooooooyoB
    db 12, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9,12   ; BooooooooooooooB
    db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12   ; BBBBBBBBBBBBBBBB

; tile: empty (used) block
spr_empty:
    db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12   ; BBBBBBBBBBBBBBBB
    db 12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12   ; BbbbbbbbbbbbbbbB
    db 12, 3,12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12, 3,12   ; BbBbbbbbbbbbbBbB
    db 12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12   ; BbbbbbbbbbbbbbbB
    db 12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12   ; BbbbbbbbbbbbbbbB
    db 12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12   ; BbbbbbbbbbbbbbbB
    db 12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12   ; BbbbbbbbbbbbbbbB
    db 12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12   ; BbbbbbbbbbbbbbbB
    db 12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12   ; BbbbbbbbbbbbbbbB
    db 12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12   ; BbbbbbbbbbbbbbbB
    db 12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12   ; BbbbbbbbbbbbbbbB
    db 12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12   ; BbbbbbbbbbbbbbbB
    db 12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12   ; BbbbbbbbbbbbbbbB
    db 12, 3,12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12, 3,12   ; BbBbbbbbbbbbbBbB
    db 12, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,12   ; BbbbbbbbbbbbbbbB
    db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12   ; BBBBBBBBBBBBBBBB

; tile: pipe top-left
spr_pipe_tl:
    db 13,13,13,13,13,13,13,13,13,13,13,13,13,13,13,13   ; GGGGGGGGGGGGGGGG
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; GgLLgggggggggggg
    db 13,13,13,13,13,13,13,13,13,13,13,13,13,13,13,13   ; GGGGGGGGGGGGGGGG

; tile: pipe top-right
spr_pipe_tr:
    db 13,13,13,13,13,13,13,13,13,13,13,13,13,13,13,13   ; GGGGGGGGGGGGGGGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13,13   ; ggggggggggggggGG
    db 13,13,13,13,13,13,13,13,13,13,13,13,13,13,13,13   ; GGGGGGGGGGGGGGGG

; tile: pipe body-left
spr_pipe_bl:
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg
    db  1,13, 5,14,14, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5   ; sGgLLggggggggggg

; tile: pipe body-right
spr_pipe_br:
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs
    db  5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 1   ; ggggggggggggggGs

; tile: stair block
spr_stair:
    db  7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7,11   ; wwwwwwwwwwwwwwwa
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db  7,11,11,11,11,11,11,11,11,11,11,11,11,11,11,15   ; waaaaaaaaaaaaaaD
    db 11,15,15,15,15,15,15,15,15,15,15,15,15,15,15,15   ; aDDDDDDDDDDDDDDD

; tile: coin
spr_coin:
    db  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1   ; ssssssssssssssss
    db  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1   ; ssssssssssssssss
    db  1, 1, 1, 1, 1, 1, 9, 9, 9, 9, 1, 1, 1, 1, 1, 1   ; ssssssoooossssss
    db  1, 1, 1, 1, 1, 9, 6, 6, 6, 6, 9, 1, 1, 1, 1, 1   ; sssssoyyyyosssss
    db  1, 1, 1, 1, 9, 6, 6, 9, 9, 6, 6, 9, 1, 1, 1, 1   ; ssssoyyooyyossss
    db  1, 1, 1, 1, 9, 6, 6, 9, 9, 6, 6, 9, 1, 1, 1, 1   ; ssssoyyooyyossss
    db  1, 1, 1, 1, 9, 6, 6, 9, 9, 6, 6, 9, 1, 1, 1, 1   ; ssssoyyooyyossss
    db  1, 1, 1, 1, 9, 6, 6, 9, 9, 6, 6, 9, 1, 1, 1, 1   ; ssssoyyooyyossss
    db  1, 1, 1, 1, 9, 6, 6, 9, 9, 6, 6, 9, 1, 1, 1, 1   ; ssssoyyooyyossss
    db  1, 1, 1, 1, 9, 6, 6, 9, 9, 6, 6, 9, 1, 1, 1, 1   ; ssssoyyooyyossss
    db  1, 1, 1, 1, 9, 6, 6, 9, 9, 6, 6, 9, 1, 1, 1, 1   ; ssssoyyooyyossss
    db  1, 1, 1, 1, 9, 6, 6, 9, 9, 6, 6, 9, 1, 1, 1, 1   ; ssssoyyooyyossss
    db  1, 1, 1, 1, 1, 9, 6, 6, 6, 6, 9, 1, 1, 1, 1, 1   ; sssssoyyyyosssss
    db  1, 1, 1, 1, 1, 1, 9, 9, 9, 9, 1, 1, 1, 1, 1, 1   ; ssssssoooossssss
    db  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1   ; ssssssssssssssss
    db  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1   ; ssssssssssssssss

; tile: flag pole
spr_flag:
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss
    db  1, 1, 1, 1, 1, 1, 1, 5,13, 1, 1, 1, 1, 1, 1, 1   ; sssssssgGsssssss

; Small Mario, 16x16, facing right
; CHARACTER PICTURES keep colour 0 = transparent, so the background shows around the outline.
; Small Mario: 16 rows x 16 bytes = 256 bytes. Drawn facing RIGHT; mirror = 1 flips it to face left.
spr_mario_s:
    db  0, 0, 0, 0, 2, 2, 2, 2, 2, 2, 0, 0, 0, 0, 0, 0   ; ....rrrrrr......
    db  0, 0, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 0, 0, 0, 0   ; ...rrrrrrrrr....
    db  0, 0, 0,12,12,12, 4, 4,12, 4, 4, 0, 0, 0, 0, 0   ; ...BBBkkBkk.....
    db  0, 0,12, 4,12, 4, 4, 4,12, 4, 4, 4, 0, 0, 0, 0   ; ..BkBkkkBkkk....
    db  0, 0,12, 4,12,12, 4, 4, 4,12, 4, 4, 4, 0, 0, 0   ; ..BkBBkkkBkkk...
    db  0, 0,12,12, 4, 4, 4, 4,12,12,12,12, 0, 0, 0, 0   ; ..BBkkkkBBBB....
    db  0, 0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0, 0, 0   ; ....kkkkkkk.....
    db  0, 0, 0, 2, 2, 8, 2, 2, 2, 2, 0, 0, 0, 0, 0, 0   ; ...rrurrrr......
    db  0, 0, 2, 2, 2, 8, 2, 2, 8, 2, 2, 2, 0, 0, 0, 0   ; ..rrrurrurrr....
    db  0, 0, 2, 2, 2, 2, 8, 8, 8, 8, 2, 2, 2, 0, 0, 0   ; ..rrrruuuurrr...
    db  0, 0, 4, 4, 2, 8, 6, 8, 8, 6, 8, 4, 4, 0, 0, 0   ; ..kkruyuuyukk...
    db  0, 0, 4, 4, 4, 8, 8, 8, 8, 8, 8, 4, 4, 0, 0, 0   ; ..kkkuuuuuukk...
    db  0, 0, 4, 4, 8, 8, 8, 8, 8, 8, 8, 8, 0, 0, 0, 0   ; ..kkuuuuuuuu....
    db  0, 0, 0, 0, 8, 8, 8, 0, 0, 8, 8, 8, 0, 0, 0, 0   ; ....uuu..uuu....
    db  0, 0, 0, 3, 3, 3, 0, 0, 0, 0, 3, 3, 3, 0, 0, 0   ; ...bbb....bbb...
    db  0, 0, 3, 3, 3, 3, 0, 0, 0, 0, 3, 3, 3, 3, 0, 0   ; ..bbbb....bbbb..

; Super Mario, 16x32, facing right
; Super Mario: 32 rows x 16 bytes = 512 bytes (draw_sprite is called with height = 32).
spr_mario_b:
    db  0, 0, 0, 0, 2, 2, 2, 2, 2, 2, 0, 0, 0, 0, 0, 0   ; ....rrrrrr......
    db  0, 0, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 0, 0, 0, 0   ; ...rrrrrrrrr....
    db  0, 0, 0,12,12,12, 4, 4,12, 4, 4, 0, 0, 0, 0, 0   ; ...BBBkkBkk.....
    db  0, 0,12, 4,12, 4, 4, 4,12, 4, 4, 4, 0, 0, 0, 0   ; ..BkBkkkBkkk....
    db  0, 0,12, 4,12,12, 4, 4, 4,12, 4, 4, 4, 0, 0, 0   ; ..BkBBkkkBkkk...
    db  0, 0,12,12, 4, 4, 4, 4,12,12,12,12, 0, 0, 0, 0   ; ..BBkkkkBBBB....
    db  0, 0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0, 0, 0   ; ....kkkkkkk.....
    db  0, 0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0, 0, 0   ; ....kkkkkkk.....
    db  0, 0, 0, 2, 2, 8, 2, 2, 2, 2, 0, 0, 0, 0, 0, 0   ; ...rrurrrr......
    db  0, 0, 2, 2, 2, 8, 2, 2, 8, 2, 2, 2, 0, 0, 0, 0   ; ..rrrurrurrr....
    db  0, 0, 2, 2, 2, 2, 8, 8, 8, 8, 2, 2, 2, 0, 0, 0   ; ..rrrruuuurrr...
    db  0, 0, 4, 4, 2, 8, 6, 8, 8, 6, 8, 4, 4, 0, 0, 0   ; ..kkruyuuyukk...
    db  0, 0, 4, 4, 4, 8, 8, 8, 8, 8, 8, 4, 4, 0, 0, 0   ; ..kkkuuuuuukk...
    db  0, 0, 4, 4, 4, 8, 8, 8, 8, 8, 8, 4, 4, 0, 0, 0   ; ..kkkuuuuuukk...
    db  0, 0, 4, 4, 8, 8, 8, 8, 8, 8, 8, 8, 0, 0, 0, 0   ; ..kkuuuuuuuu....
    db  0, 0, 4, 4, 8, 8, 8, 8, 8, 8, 8, 8, 0, 0, 0, 0   ; ..kkuuuuuuuu....
    db  0, 0, 4, 4, 8, 8, 8, 8, 8, 8, 8, 8, 0, 0, 0, 0   ; ..kkuuuuuuuu....
    db  0, 0, 4, 4, 8, 8, 8, 8, 8, 8, 8, 8, 0, 0, 0, 0   ; ..kkuuuuuuuu....
    db  0, 0, 4, 4, 8, 8, 8, 8, 8, 8, 8, 8, 0, 0, 0, 0   ; ..kkuuuuuuuu....
    db  0, 0, 4, 4, 8, 8, 8, 8, 8, 8, 8, 8, 0, 0, 0, 0   ; ..kkuuuuuuuu....
    db  0, 0, 0, 0, 8, 8, 8, 0, 0, 8, 8, 8, 0, 0, 0, 0   ; ....uuu..uuu....
    db  0, 0, 0, 0, 8, 8, 8, 0, 0, 8, 8, 8, 0, 0, 0, 0   ; ....uuu..uuu....
    db  0, 0, 0, 0, 8, 8, 8, 0, 0, 8, 8, 8, 0, 0, 0, 0   ; ....uuu..uuu....
    db  0, 0, 0, 0, 8, 8, 8, 0, 0, 8, 8, 8, 0, 0, 0, 0   ; ....uuu..uuu....
    db  0, 0, 0, 0, 8, 8, 8, 0, 0, 8, 8, 8, 0, 0, 0, 0   ; ....uuu..uuu....
    db  0, 0, 0, 0, 8, 8, 8, 0, 0, 8, 8, 8, 0, 0, 0, 0   ; ....uuu..uuu....
    db  0, 0, 0, 3, 3, 3, 0, 0, 0, 0, 3, 3, 3, 0, 0, 0   ; ...bbb....bbb...
    db  0, 0, 0, 3, 3, 3, 0, 0, 0, 0, 3, 3, 3, 0, 0, 0   ; ...bbb....bbb...
    db  0, 0, 0, 3, 3, 3, 0, 0, 0, 0, 3, 3, 3, 0, 0, 0   ; ...bbb....bbb...
    db  0, 0, 3, 3, 3, 3, 0, 0, 0, 0, 3, 3, 3, 3, 0, 0   ; ..bbbb....bbbb..
    db  0, 0, 3, 3, 3, 3, 0, 0, 0, 0, 3, 3, 3, 3, 0, 0   ; ..bbbb....bbbb..
    db  0, 0, 3, 3, 3, 3, 0, 0, 0, 0, 3, 3, 3, 3, 0, 0   ; ..bbbb....bbbb..

; Goomba, 16x16
; Enemy pictures, 16 x 16 each. The Goomba is drawn alternately normal/mirrored every 8 ticks to look like
; it waddles (see en_draw_one). The Koopa is drawn facing right and mirrored when walking left.
spr_goomba:
    db  0, 0, 0, 0, 0, 0, 3, 3, 3, 3, 0, 0, 0, 0, 0, 0   ; ......bbbb......
    db  0, 0, 0, 0, 3, 3, 3, 3, 3, 3, 3, 3, 0, 0, 0, 0   ; ....bbbbbbbb....
    db  0, 0, 0, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 0, 0, 0   ; ...bbbbbbbbbb...
    db  0, 0, 3, 3, 7, 7, 3, 3, 3, 3, 7, 7, 3, 3, 0, 0   ; ..bbwwbbbbwwbb..
    db  0, 0, 3, 3, 7,15, 3, 3, 3, 3,15, 7, 3, 3, 0, 0   ; ..bbwDbbbbDwbb..
    db  0, 3, 3, 3, 7, 7, 3, 3, 3, 3, 7, 7, 3, 3, 3, 0   ; .bbbwwbbbbwwbbb.
    db  0, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 0   ; .bbbbbbbbbbbbbb.
    db  0, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 0   ; .bbbbbbbbbbbbbb.
    db  0, 0, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 0, 0   ; ..bbbbbbbbbbbb..
    db  0, 0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0, 0   ; ....kkkkkkkk....
    db  0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0   ; ...kkkkkkkkkk...
    db  0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0   ; ...kkkkkkkkkk...
    db  0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0   ; ...kkkkkkkkkk...
    db  0, 0,12,12,12,12, 4, 4, 4, 4,12,12,12,12, 0, 0   ; ..BBBBkkkkBBBB..
    db  0, 0,12,12,12,12,12, 0, 0, 0, 0,12,12,12,12, 0   ; ..BBBBB....BBBB.
    db  0, 0,12,12,12,12,12, 0, 0, 0, 0,12,12,12,12, 0   ; ..BBBBB....BBBB.

; Goomba after a stomp (flat)
spr_goomba_flat:
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 0, 0, 0   ; ...bbbbbbbbbb...
    db  0, 3, 3, 3, 7, 7, 3, 3, 3, 3, 7, 7, 3, 3, 3, 0   ; .bbbwwbbbbwwbbb.
    db  0, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 0   ; .bbbbbbbbbbbbbb.
    db  0, 0, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 0, 0   ; ..bbbbbbbbbbbb..
    db  0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0   ; ...kkkkkkkkkk...
    db  0, 0,12,12,12,12, 4, 4, 4, 4,12,12,12,12, 0, 0   ; ..BBBBkkkkBBBB..
    db  0, 0,12,12,12,12,12, 0, 0, 0, 0,12,12,12,12, 0   ; ..BBBBB....BBBB.
    db  0, 0,12,12,12,12,12, 0, 0, 0, 0,12,12,12,12, 0   ; ..BBBBB....BBBB.

; Koopa Troopa, 16x16, facing right
spr_koopa:
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 4, 4, 0, 0, 0, 0   ; .........kkk....
    db  0, 0, 0, 0, 0, 0, 0, 0, 4, 4, 4, 4, 4, 0, 0, 0   ; ........kkkkk...
    db  0, 0, 0, 0, 0, 0, 0, 0, 4, 7,15, 4, 4, 0, 0, 0   ; ........kwDkk...
    db  0, 0, 0, 0, 0, 0, 0, 0, 4, 4, 4, 4, 4, 0, 0, 0   ; ........kkkkk...
    db  0, 0, 0, 0, 0, 0, 0, 4, 4, 4, 4, 4, 0, 0, 0, 0   ; .......kkkkk....
    db  0, 0, 0, 0,13,13,13,13, 5, 5, 5, 0, 0, 0, 0, 0   ; ....GGGGggg.....
    db  0, 0, 0,13, 5, 5, 5,14, 5, 5, 5,13, 0, 0, 0, 0   ; ...GgggLgggG....
    db  0, 0,13, 5, 5,14,14, 5, 5, 5, 5, 5,13, 0, 0, 0   ; ..GggLLgggggG...
    db  0, 0,13, 5,14,14, 5, 5, 5, 5, 5, 5,13, 0, 0, 0   ; ..GgLLggggggG...
    db  0, 0,13, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 0, 0, 0   ; ..GgggggggggG...
    db  0, 0,13,13, 5, 5, 5, 5, 5, 5, 5,13,13, 0, 0, 0   ; ..GGgggggggGG...
    db  0, 0, 0,13,13,13,13,13,13,13,13,13, 0, 0, 0, 0   ; ...GGGGGGGGG....
    db  0, 0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0, 0, 0   ; ....kkkkkkk.....
    db  0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0, 0   ; ...kkkkkkkkk....
    db  0, 0, 0, 6, 6, 6, 0, 0, 0, 6, 6, 6, 0, 0, 0, 0   ; ...yyy...yyy....
    db  0, 0, 6, 6, 6, 6, 0, 0, 0, 6, 6, 6, 6, 0, 0, 0   ; ..yyyy...yyyy...

; Koopa shell
spr_shell:
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0,13,13,13,13,13,13,13,13, 0, 0, 0, 0   ; ....GGGGGGGG....
    db  0, 0, 0,13, 5, 5, 5, 5, 5, 5, 5, 5,13, 0, 0, 0   ; ...GggggggggG...
    db  0, 0,13, 5, 5,14,14, 5, 5, 5,14,14, 5,13, 0, 0   ; ..GggLLgggLLgG..
    db  0, 0,13, 5,14,14, 5, 5, 5, 5,14,14, 5,13, 0, 0   ; ..GgLLggggLLgG..
    db  0, 0,13, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5,13, 0, 0   ; ..GggggggggggG..
    db  0, 0,13,13, 5, 5, 5, 5, 5, 5, 5, 5,13,13, 0, 0   ; ..GGggggggggGG..
    db  0, 0, 0, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 0, 0, 0   ; ...wwwwwwwwww...
    db  0, 0, 0, 7,15, 7,15, 7,15, 7,15, 7,15, 0, 0, 0   ; ...wDwDwDwDwD...
    db  0, 0, 0, 0, 7, 7, 7, 7, 7, 7, 7, 7, 0, 0, 0, 0   ; ....wwwwwwww....
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................

; Mushroom power-up
; Power-up mushroom, 16 x 16 (drawn by mush_draw).
spr_mushroom:
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 2, 2, 2, 2, 0, 0, 0, 0, 0, 0   ; ......rrrr......
    db  0, 0, 0, 0, 2, 2, 2, 2, 2, 2, 2, 2, 0, 0, 0, 0   ; ....rrrrrrrr....
    db  0, 0, 0, 2, 2, 7, 7, 2, 2, 2, 2, 7, 7, 0, 0, 0   ; ...rrwwrrrrww...
    db  0, 0, 2, 7, 7, 7, 7, 2, 2, 7, 7, 7, 7, 2, 0, 0   ; ..rwwwwrrwwwwr..
    db  0, 2, 2, 7, 7, 7, 7, 2, 2, 7, 7, 7, 7, 2, 2, 0   ; .rrwwwwrrwwwwrr.
    db  0, 2, 2, 2, 7, 7, 2, 2, 2, 2, 7, 7, 2, 2, 2, 0   ; .rrrwwrrrrwwrrr.
    db  0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 0   ; .rrrrrrrrrrrrrr.
    db  0, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 0, 0   ; ..rrrrrrrrrrrr..
    db  0, 0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0, 0   ; ....kkkkkkkk....
    db  0, 0, 0, 4, 4,15, 4, 4, 4, 4,15, 4, 4, 0, 0, 0   ; ...kkDkkkkDkk...
    db  0, 0, 0, 4, 4,15, 4, 4, 4, 4,15, 4, 4, 0, 0, 0   ; ...kkDkkkkDkk...
    db  0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0   ; ...kkkkkkkkkk...
    db  0, 0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 4, 0, 0, 0, 0   ; ....kkkkkkkk....
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
    db  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; ................
