; level.asm - Module 3: level map, tile drawing, map access
;
; Map = 60 columns x 12 rows, one byte per tile, stored row after row,
;   so the byte for (col,row) is at  level_map + row*60 + col.
; Row 0 is the HUD strip, rows 10-11 are ground, Mario stands on row 9.
; level_orig never changes; level_map is the working copy the game edits.

; tile names, so the map below can be read like a picture (codes from manual A.2)
; HOW THE MAP WORKS
; The level is a grid of 60 columns x 12 rows, one BYTE per tile, stored row after row:
;         address of tile (col,row) = level_map + row * 60 + col
; Pixel position and tile position are related by the tile size: tile = pixel / 16 (SHR by 4),
; pixel = tile * 16 (SHL by 4). A tile row is 16 pixels, so the 12 rows fill 192 pixels.
;
; TWO COPIES: level_orig is the pristine design and never changes (it lives in the program image).
; level_map is the working copy the game edits (blocks get hit, coins vanish). reset_map copies
; original -> working, which is how every restart brings the level back.
;
; The one-letter names below are only a convenience so the map data reads like a picture. They are NASM
; constants (equ), not registers, and each stands for a tile code from manual A.2 / consts.inc.
_   equ 0   ; sky
G   equ 1   ; ground
B   equ 2   ; brick
Q   equ 3   ; ? block (coin)
M   equ 4   ; ? block (mushroom)
X   equ 5   ; empty block
p6  equ 6   ; pipe top-left
p7  equ 7   ; pipe top-right
p8  equ 8   ; pipe body-left
p9  equ 9   ; pipe body-right
S   equ 10  ; stair block
O   equ 11  ; coin
F   equ 12  ; flag pole

camera_x dw 0               ; left edge of the screen in the world, in pixels (owned by Module 6)

; The level design, 12 rows of 60 tiles (read it as a picture; the "; row N" tag ends every line).
; What is where (columns counted from 0):
;   ground   rows 10-11, with two PITS: columns 20-21 and columns 44-46 (nothing under them = fall to death)
;   pipes    short: columns 28-29 (rows 8-9);  tall: columns 36-37 (rows 7-9)
;   ? blocks row 6: coin blocks at columns 10, 24, 32;  mushroom blocks at columns 12 and 40
;   bricks   row 6: columns 9, 11, 13, 31, 33, 34, 38
;   coins    free coins: row 8 columns 15-17 and 24-26, row 4 columns 31-34 (10 in total)
;   stairs   a 4-step staircase rising to the right, columns 48-51 (highest step at column 51, row 6)
;   flag     the pole is column 56, rows 2-9 (FLAG_COL in consts.inc)
; Enemy start columns are NOT here; they are in spawn_table (enemies.asm). Mario starts at column 2.
level_orig:
    db _ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_    ; row 0
    db _ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_    ; row 1
    db _ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,F ,_ ,_ ,_    ; row 2
    db _ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,F ,_ ,_ ,_    ; row 3
    db _ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,O ,O ,O ,O ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,F ,_ ,_ ,_    ; row 4
    db _ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,F ,_ ,_ ,_    ; row 5
    db _ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,B ,Q ,B ,M ,B ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,Q ,_ ,_ ,_ ,_ ,_ ,_ ,B ,Q ,B ,B ,_ ,_ ,_ ,B ,_ ,M ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,S ,_ ,_ ,_ ,_ ,F ,_ ,_ ,_    ; row 6
    db _ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,p6,p7,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,S ,S ,_ ,_ ,_ ,_ ,F ,_ ,_ ,_    ; row 7
    db _ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,O ,O ,O ,_ ,_ ,_ ,_ ,_ ,_ ,O ,O ,O ,_ ,p6,p7,_ ,_ ,_ ,_ ,_ ,_ ,p8,p9,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,S ,S ,S ,_ ,_ ,_ ,_ ,F ,_ ,_ ,_    ; row 8
    db _ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,p8,p9,_ ,_ ,_ ,_ ,_ ,_ ,p8,p9,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,_ ,S ,S ,S ,S ,_ ,_ ,_ ,_ ,F ,_ ,_ ,_    ; row 9
    db G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,_ ,_ ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,_ ,_ ,_ ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G    ; row 10
    db G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,_ ,_ ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,_ ,_ ,_ ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G ,G    ; row 11

; The WORKING map: 60 * 12 = 720 bytes, all zero in the program file. reset_map fills it from level_orig
; before every attempt, so never read it before start_level has run.
level_map:
    times LEVEL_COLS*LEVEL_ROWS db 0

; ---------- reset_map: working map = fresh copy of the original ----------
; Working map := fresh copy of the original design (blocks, bricks and coins all come back).
; Method : REP MOVSW, 360 words = 720 bytes, DS:SI = level_orig -> ES:DI = level_map (ES set equal to DS).
; Input  : none.   Output : none.   Preserves all registers.   Called by start_level.
reset_map:
    push cx
    push si
    push di
    push es
    push ds
    pop  es                         ; ES = DS (a .COM has one segment)
    mov  si, level_orig         ; source: the untouched design
    mov  di, level_map          ; destination: the working copy
    mov  cx, LEVEL_COLS*LEVEL_ROWS/2
    rep  movsw                      ; copy 720 bytes as 360 words
    pop  es
    pop  di
    pop  si
    pop  cx
    ret

; ---------- get_tile(col, row) -> AX = tile code ----------
; Outside the map the answer is sky (0). AX holds the result, so it is not preserved.
; Read ONE tile code from the working map.
; Stack  : push col, push row, call  ->  row [bp+4], col [bp+6]   (RET 4)
; Output : AX = tile code (0-12). Outside the map the answer is 0 (sky), so pits and the area above the
;          level count as empty space. The range test is UNSIGNED, which also rejects negative values.
; Index  : row * 60 + col (MUL clobbers DX, saved). Preserves everything except AX.
get_tile:
    push bp
    mov  bp, sp
    push bx
    push dx
    mov  ax, [bp+6]                 ; col
    cmp  ax, LEVEL_COLS
    jae  .outside                   ; unsigned: also catches negative col
    mov  bx, [bp+4]                 ; row
    cmp  bx, LEVEL_ROWS
    jae  .outside
    mov  ax, bx
    mov  dx, LEVEL_COLS
    mul  dx                         ; AX = row * 60
    add  ax, [bp+6]                 ; + col
    mov  bx, ax                 ; BX = index into the map
    mov  al, [level_map+bx]         ; one byte from the working map
    xor  ah, ah
    jmp  .done
.outside:
    xor  ax, ax                     ; sky
.done:
    pop  dx
    pop  bx
    pop  bp
    ret  4

; ---------- set_tile(col, row, code): change one tile in the working map ----------
; Change ONE tile of the working map (this is how blocks are hit, bricks broken and coins collected).
; Stack  : push col, push row, push code, call  ->  code [bp+4], row [bp+6], col [bp+8]   (RET 6)
; Output : none. A position outside the map is silently ignored.   Preserves all registers.
set_tile:
    push bp
    mov  bp, sp
    push ax
    push bx
    push dx
    mov  ax, [bp+8]                 ; col
    cmp  ax, LEVEL_COLS
    jae  .done                  ; column outside the map: ignore
    mov  bx, [bp+6]                 ; row
    cmp  bx, LEVEL_ROWS
    jae  .done                  ; row outside the map: ignore
    mov  ax, bx
    mov  dx, LEVEL_COLS
    mul  dx                     ; AX = row * 60
    add  ax, [bp+8]             ; + col
    mov  bx, ax                 ; BX = index into the map
    mov  al, [bp+4]                 ; new tile code
    mov  [level_map+bx], al     ; store the new tile code
.done:
    pop  dx
    pop  bx
    pop  ax
    pop  bp
    ret  6

; ---------- draw_tile(code, x, y): draw one tile's picture at screen x, y ----------
; Fast path: a tile that lies fully on screen is copied row by row with REP MOVSW
; (tile pictures have no transparent pixels). A tile cut off by the left or right edge
; goes through draw_sprite, which clips.
; Draw one 16x16 tile picture at a screen position.
; Stack  : push code, push x, push y, call  ->  y [bp+4], x [bp+6], code [bp+8]   (RET 6)
; Two paths:
;   FAST    x in 0..304 and y in 0..176: the tile is fully on screen, so copy its 16 rows with REP MOVSW
;           (8 words per row, then add 304 to reach the same column on the next screen row).
;   GENERAL anything else (cut off by the left/right edge): hand it to draw_sprite, which clips.
; Tile 0 (sky) draws nothing. Preserves all registers.
draw_tile:
    push bp
    mov  bp, sp
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push es
    mov  bx, [bp+8]                 ; tile code
    or   bx, bx
    jz   .done                      ; sky has no picture
    mov  ax, [bp+6]                 ; x
    cmp  ax, SCREEN_W-TILE_SIZE
    ja   .general                   ; unsigned: catches x < 0 and x > 304
    mov  dx, [bp+4]                 ; y
    cmp  dx, PLAY_H-TILE_SIZE
    ja   .general               ; y outside 0..176: use the clipping path too
    shl  bx, 1                      ; the table holds words, so index = code * 2
    mov  si, [tile_art+bx]          ; SI = address of this tile's picture (indexed addressing)
    mov  di, dx
    shl  di, 8
    shl  dx, 6
    add  di, dx                     ; DI = y * 320
    add  di, ax                     ; + x
    mov  es, [draw_seg]
    mov  bx, TILE_SIZE              ; 16 rows
.row:
    mov  cx, TILE_SIZE/2            ; 8 words = 16 pixels
    rep  movsw
    add  di, SCREEN_W-TILE_SIZE     ; next row of the screen
    dec  bx
    jnz  .row
    jmp  .done                  ; fast path finished
.general:
    shl  bx, 1
    push word [tile_art+bx]         ; picture
    push word [bp+6]                ; x
    push word [bp+4]                ; y
    push TILE_SIZE                  ; height 16
    push 0                          ; not mirrored
    call draw_sprite
.done:
    pop  es
    pop  di
    pop  si
    pop  dx
    pop  cx
    pop  bx
    pop  ax
    pop  bp
    ret  6

; ---------- draw_map: draw the part of the map the camera sees ----------
; Walks the map bytes directly. Draws up to 21 columns (20 + one partly visible).
; Sky is skipped: the caller clears the buffer first.
dm_cols dw 0                        ; how many columns to draw this time
; Draw the part of the map the camera can see (called once per frame by drw_world, after buf_clear).
; Input  : none (reads camera_x).   Output : none.   Preserves all registers.
; Method : camera_x / 16 = first visible column; camera_x mod 16 = how many pixels that column is scrolled
;          off the left edge. Up to 21 columns are drawn (20 fit + 1 partly visible at the right). For
;          every row and column the tile byte is fetched straight from the map (SI walks along a row, +60
;          moves one row down) and sent to draw_tile at screen x = column*16 - scroll, y = row*16.
; Sky tiles are skipped because the frame buffer was already cleared to sky.
; Registers inside : SI = map byte, DI = scroll, DX = row, CX = screen column.
draw_map:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov  bx, [camera_x]
    mov  di, bx
    and  di, 15                     ; DI = pixels the first column is scrolled left
    shr  bx, 4                      ; BX = first world column (camera_x / 16)
    mov  ax, LEVEL_COLS
    sub  ax, bx                     ; columns left in the map
    cmp  ax, VIS_COLS+1
    jbe  .have_cols
    mov  ax, VIS_COLS+1             ; never more than 21
.have_cols:
    mov  [dm_cols], ax          ; remember how many columns this frame
    mov  si, level_map
    add  si, bx                     ; SI -> row 0, first visible column
    xor  dx, dx                     ; DX = row 0..11
.row:
    push si                         ; remember where this row starts
    xor  cx, cx                     ; CX = screen column
.col:
    mov  al, [si]                   ; tile code
    inc  si
    or   al, al
    jz   .next                      ; sky: nothing to draw
    xor  ah, ah
    push ax                         ; code
    mov  ax, cx
    shl  ax, 4
    sub  ax, di                     ; screen x = column*16 - scroll
    push ax
    mov  ax, dx
    shl  ax, 4
    push ax                         ; y = row*16
    call draw_tile              ; draw one tile (code, x, y are on the stack)
.next:
    inc  cx
    cmp  cx, [dm_cols]
    jb   .col                   ; more columns in this row
    pop  si
    add  si, LEVEL_COLS             ; same column, next row
    inc  dx
    cmp  dx, LEVEL_ROWS
    jb   .row                   ; more rows
    pop  di
    pop  si
    pop  dx
    pop  cx
    pop  bx
    pop  ax
    ret
