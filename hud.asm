; hud.asm - Module 13, part 2: text, decimal numbers and the HUD
;
; THE WHOLE PART IN SIX LINES:
;   1. A letter is 8 bytes (8 rows of 8 bits, see font.asm). draw_bitmap8 walks the bits: a 1 is
;      painted in the chosen colour, a 0 is left alone. draw_text puts letters side by side.
;   2. A number is turned into digits by dividing by 10 again and again; the remainder is the
;      next digit. The score is 32 bits, so each step is two DIVs: first the high word, then the
;      low word together with the remainder. (draw_num32 does this and draws the digits.)
;   3. Drawing the HUD takes a few thousand instructions, but its numbers change rarely. So it is
;      drawn into its own 320x16 picture (hud_strip) ONLY when something it shows has changed.
;   4. Every frame the finished strip is copied over the top 16 rows of the frame buffer
;      with REP MOVSW. That is cheap, and it puts the HUD on top of everything.
;   5. To draw INTO the strip, draw_seg (Module 2) is pointed at it for a moment. Every drawing
;      procedure already draws wherever draw_seg says, so none of them needs to know.
;   6. "Changed?" = a snapshot of the 6 values the HUD shows, compared with the last drawn one.
;
; Text procedure signatures (Module 14 uses these for its screens; none of them clips, keep text on screen):
;   draw_text(string, x, y, colour)               string = zero-ended, capital letters, digits, a few signs
;   draw_num32(low, high, digits, x, y, colour)   zero-padded; too few digits shows only the lowest ones
;   draw_bitmap8(picture, x, y, colour)           8 bytes, 1 = paint

; DATA
;   hud_seg  : a SEGMENT value chosen so that offset 0 of that segment is the first byte of hud_strip.
;              (Segments are 16 bytes apart, so segment = CS + hud_strip/16; hud_strip is aligned to 16.)
;   hud_now  : snapshot of the 6 values the HUD shows right now: score lo, score hi, coins, time, lives,
;              player_h (each one word).     hud_last : the snapshot that is currently drawn in the strip.
;   num_lo / num_hi : working copy of the 32-bit number being turned into decimal digits.
;   num_buf  : the resulting digits as a zero-ended string (up to 7 digits + the 0).
;   s_xxx    : the label texts. Only capital letters, digits and a few signs exist in the font.
hud_seg   dw 0                      ; segment number that makes hud_strip look like "video memory" offset 0
hud_now   dw 0, 0, 0, 0, 0, 0      ; snapshot of what the HUD shows now ...
hud_last  dw 0, 0, 0, 0, 0, 0      ; ... and of what is drawn in the strip
num_lo    dw 0                      ; working copy of the number being converted
num_hi    dw 0
num_buf   times 8 db 0              ; its digits as text

s_score   db 'SCORE', 0
s_coins   db 'COINS', 0
s_world   db 'WORLD', 0
s_world_v db '1-1', 0
s_time    db 'TIME', 0
s_lives   db 'LIVES', 0
s_hp      db 'HP', 0
s_x       db 'X', 0

        align 16                    ; so that hud_strip starts on a paragraph: segment hud_seg, offset 0
hud_strip times HUD_H*SCREEN_W db 0

; ---------- draw_bitmap8(picture, x, y, colour): 8 x 8 pixels, a 1-bit paints, a 0-bit is left alone ----------
; Draw one 8x8 one-colour picture (a font letter or a heart) into the current surface (draw_seg).
; Stack  : push picture, x, y, colour, call  ->  colour [bp+4], y [bp+6], x [bp+8], picture [bp+10]   (RET 8)
; Method : each of the 8 bytes is one row; SHL moves the leftmost bit into the carry flag: carry = 1 paints
;          the pixel in the colour, carry = 0 leaves the background alone (transparent).
; No clipping: keep the 8x8 square on screen.   Preserves all registers.
draw_bitmap8:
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
    mov  si, [bp+10]                ; picture
    mov  ax, [bp+6]                 ; y
    mov  dx, SCREEN_W
    mul  dx                         ; AX = y * 320
    add  ax, [bp+8]                 ; + x
    mov  di, ax
    mov  bl, [bp+4]                 ; colour
    mov  dx, 8                      ; 8 rows
.row:
    lodsb                           ; AL = this row's 8 pixels
    mov  cx, 8
.bit:
    shl  al, 1                      ; leftmost pixel moves into the carry flag
    jnc  .skip
    mov  [es:di], bl
.skip:
    inc  di
    loop .bit
    add  di, SCREEN_W-8             ; start of the next row
    dec  dx
    jnz  .row
    pop  es
    pop  di
    pop  si
    pop  dx
    pop  cx
    pop  bx
    pop  ax
    pop  bp
    ret  8

; ---------- draw_text(string, x, y, colour) ----------
; Draw a zero-ended string with the 8x8 font, one letter every 8 pixels.
; Stack  : push string, x, y, colour, call  ->  colour [bp+4], y [bp+6], x [bp+8], string [bp+10]   (RET 8)
; Letter -> picture : code - 32 (the font starts at the space), 59 glyphs (ASCII 32..90). Anything outside
;          that range (lower case, other signs) is drawn as the blank. Picture address = font + index * 8.
; No clipping.   Preserves all registers.
draw_text:
    push bp
    mov  bp, sp
    push ax
    push si
    push di
    mov  si, [bp+10]                ; string
    mov  di, [bp+8]                 ; x of the next letter
.next:
    mov  al, [si]
    inc  si
    or   al, al
    jz   .done                      ; zero ends the string
    sub  al, 32                     ; the table starts at the space
    cmp  al, 59                     ; unsigned: also catches anything below a space
    jb   .known
    xor  al, al                     ; no picture for it: draw the blank
.known:
    xor  ah, ah
    shl  ax, 3                      ; 8 bytes per letter
    add  ax, font
    push ax                         ; picture
    push di                         ; x
    push word [bp+6]                ; y
    push word [bp+4]                ; colour
    call draw_bitmap8
    add  di, 8                      ; next letter 8 pixels to the right
    jmp  .next
.done:
    pop  di
    pop  si
    pop  ax
    pop  bp
    ret  8

; ---------- draw_num32(low, high, digits, x, y, colour): a 32-bit number in decimal, zero-padded ----------
; Draw a 32-bit unsigned number in decimal, zero-padded to a fixed number of digits.
; Stack  : push low, high, digits, x, y, colour, call
;          colour [bp+4], y [bp+6], x [bp+8], digits [bp+10], high [bp+12], low [bp+14]   (RET 12)
; Digits : 1..7. If the number has more digits than asked, only the LOWEST ones show.
; Method : repeated division by 10 fills num_buf from the RIGHT. A 32-bit / 16-bit division needs two DIVs:
;            first  high / 10  -> new high word, remainder in DX;
;            then   (DX:low) / 10 -> new low word, remainder = the digit.
;          Adding '0' (30h) turns the digit into its character. Then draw_text prints num_buf.
; Preserves all registers (num_lo, num_hi and num_buf are clobbered).
draw_num32:
    push bp
    mov  bp, sp
    push ax
    push bx
    push cx
    push dx
    mov  ax, [bp+14]
    mov  [num_lo], ax
    mov  ax, [bp+12]
    mov  [num_hi], ax
    mov  bx, [bp+10]                ; BX = how many digits (at most 7)
    mov  byte [num_buf+bx], 0       ; the text ends after the last digit
    mov  cx, 10
.digit:
    or   bx, bx
    jz   .show
    dec  bx                         ; fill the digits from the right
    mov  ax, [num_hi]
    xor  dx, dx
    div  cx                         ; high word / 10: AX = new high word, DX = remainder
    mov  [num_hi], ax
    mov  ax, [num_lo]               ; DX:AX = (remainder, low word) ...
    div  cx                         ; ... / 10: AX = new low word, DX = the digit (0..9)
    mov  [num_lo], ax
    add  dl, '0'                    ; digit -> character
    mov  [num_buf+bx], dl
    jmp  .digit
.show:
    push num_buf
    push word [bp+8]
    push word [bp+6]
    push word [bp+4]
    call draw_text
    pop  dx
    pop  cx
    pop  bx
    pop  ax
    pop  bp
    ret  12

; ---------- hud_init: work out hud_seg and force the first drawing ----------
; Prepare the HUD (called once by init).
;   * hud_seg := CS + hud_strip/16 so a segment:0 address reaches hud_strip,
;   * hud_last := 0FFFFh in all six words (no real HUD can look like that), so the first hud_check always
;     sees a difference and draws the strip.
; Preserves all registers.
hud_init:
    push ax
    push bx
    push cx
    push di
    push es
    mov  ax, hud_strip
    shr  ax, 4                      ; the strip's offset in paragraphs ...
    mov  bx, cs
    add  ax, bx                     ; ... added to the segment: offset 0 of segment hud_seg is hud_strip
    mov  [hud_seg], ax
    push ds
    pop  es
    mov  di, hud_last
    mov  cx, 6
    mov  ax, 0FFFFh                 ; no real HUD can look like this, so the first check redraws it
    rep  stosw
    pop  es
    pop  di
    pop  cx
    pop  bx
    pop  ax
    ret

; ---------- hud_render: draw everything the HUD shows into hud_strip ----------
; Draw the whole HUD into hud_strip (a 320 x 16 picture), NOT into the frame buffer. Slow (thousands of
; instructions), so hud_check only calls it when something changed.
; Trick  : draw_seg is swapped to hud_seg for the duration; every drawing routine writes where draw_seg says,
;          so none of them needed to change. The old draw_seg is pushed first and put back at the end.
; Layout : top row (y = 0) labels   SCORE x8   COINS x72   WORLD x128   TIME x184   LIVES x232   HP x280
;          bottom row (y = 8) values: 6-digit score at x8, "X" and 2-digit coins at 72/80, "1-1" at 128,
;          3-digit time at 184, "X" and 2-digit lives at 232/240, two hearts at x280 and x292.
; Hearts : health = player_h / 16 (1 or 2). Heart 1 is full red when health >= 1, heart 2 when health >= 2,
;          otherwise an empty dark-gray outline.
; Preserves all registers.
hud_render:
    push ax
    push bx
    push cx
    push di
    push es
    push word [draw_seg]            ; remember where the game normally draws
    mov  ax, [hud_seg]
    mov  [draw_seg], ax             ; from now on every drawing procedure paints the strip
    mov  es, ax
    xor  di, di
    mov  ax, COL_SKY*257
    mov  cx, HUD_H*SCREEN_W/2
    rep  stosw                      ; background

    push s_score                    ; labels (top row) ...
    push 8
    push 0
    push COL_WHITE
    call draw_text              ; draw a label
    push s_coins
    push 72
    push 0
    push COL_WHITE
    call draw_text
    push s_world
    push 128
    push 0
    push COL_WHITE
    call draw_text
    push s_time
    push 184
    push 0
    push COL_WHITE
    call draw_text
    push s_lives
    push 232
    push 0
    push COL_WHITE
    call draw_text
    push s_hp
    push 280
    push 0
    push COL_WHITE
    call draw_text

    push word [score_lo]            ; ... and values (bottom row)
    push word [score_hi]
    push 6
    push 8
    push 8
    push COL_WHITE
    call draw_num32
    push s_x
    push 72
    push 8
    push COL_WHITE
    call draw_text
    push word [coins]
    push 0
    push 2
    push 80
    push 8
    push COL_WHITE
    call draw_num32
    push s_world_v
    push 128
    push 8
    push COL_WHITE
    call draw_text
    push word [time_left]
    push 0
    push 3
    push 184
    push 8
    push COL_WHITE
    call draw_num32
    push s_x
    push 232
    push 8
    push COL_WHITE
    call draw_text
    push word [lives]
    push 0
    push 2
    push 240
    push 8
    push COL_WHITE
    call draw_num32

    mov  bx, [player_h]
    shr  bx, 4                      ; health: 1 for Small Mario, 2 for Super Mario
    mov  ax, heart_empty            ; first heart: filled when health >= 1
    mov  cx, COL_DGRAY
    cmp  bx, 1
    jb   .h1
    mov  ax, heart_full
    mov  cx, COL_RED
.h1:
    push ax
    push 280
    push 8
    push cx
    call draw_bitmap8
    mov  ax, heart_empty            ; second heart: filled when health >= 2
    mov  cx, COL_DGRAY
    cmp  bx, 2
    jb   .h2
    mov  ax, heart_full
    mov  cx, COL_RED
.h2:
    push ax
    push 292
    push 8
    push cx
    call draw_bitmap8

    pop  ax
    mov  [draw_seg], ax             ; back to drawing into the frame buffer
    pop  es
    pop  di
    pop  cx
    pop  bx
    pop  ax
    ret

; ---------- hud_check: redraw the strip if anything the HUD shows has changed ----------
; Redraw the strip ONLY IF something it shows has changed.
; Method : copy the six displayed values into hud_now, compare it word by word with hud_last using
;          REPE CMPSW; if they differ, copy hud_now over hud_last and call hud_render.
; Preserves all registers.
hud_check:
    push ax
    push cx
    push si
    push di
    push es
    mov  ax, [score_lo]
    mov  [hud_now], ax
    mov  ax, [score_hi]
    mov  [hud_now+2], ax
    mov  ax, [coins]
    mov  [hud_now+4], ax
    mov  ax, [time_left]
    mov  [hud_now+6], ax
    mov  ax, [lives]
    mov  [hud_now+8], ax
    mov  ax, [player_h]
    mov  [hud_now+10], ax
    push ds
    pop  es                         ; ES = DS: compare the two snapshots word by word
    mov  si, hud_now
    mov  di, hud_last
    mov  cx, 6
    repe cmpsw                  ; compare 6 words; stops early at the first difference
    je   .same                      ; all six equal: the strip is up to date
    mov  si, hud_now
    mov  di, hud_last
    mov  cx, 6
    rep  movsw                      ; remember what we are about to draw
    call hud_render
.same:
    pop  es
    pop  di
    pop  si
    pop  cx
    pop  ax
    ret

; ---------- hud_draw: 5.13 step 9, the HUD goes over the top 16 rows of the frame buffer ----------
; STEP 9: put the HUD on the frame. hud_check updates the strip if needed, then REP MOVSW copies the 16 rows
; (HUD_H * 320 bytes) over the top of the frame buffer. This is cheap, and it puts the HUD on top of everything.
; Preserves all registers.
hud_draw:
    push cx
    push si
    push di
    push es
    call hud_check              ; refresh the strip if needed
    mov  es, [draw_seg]             ; the frame buffer
    xor  di, di
    mov  si, hud_strip
    mov  cx, HUD_H*SCREEN_W/2
    rep  movsw
    pop  es
    pop  di
    pop  si
    pop  cx
    ret
