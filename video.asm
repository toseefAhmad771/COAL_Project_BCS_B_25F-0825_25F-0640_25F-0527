; video.asm - Module 2: video mode, palette, pixel and rectangle primitives
;
; Calling convention (whole project):
;   - arguments are pushed left to right, then CALL
;   - the procedure reads them through BP and cleans them with RET n
;   - every procedure preserves all registers it does not return

; VGA MODE 13h IN ONE PARAGRAPH: video memory is a flat block of 64000 bytes starting at segment 0A000h.
; One byte = one pixel (a palette index 0-255, we use 0-15). The byte for pixel (x, y) is at offset
; y * 320 + x, so the picture is stored row after row, left to right, top to bottom.
;
; draw_seg is the SEGMENT every drawing routine writes into (it is loaded into ES before each store).
; It starts as 0A000h (the screen) but buf_alloc changes it to the off-screen frame buffer, and
; hud_render points it at the HUD strip for a moment. That single variable is what lets the same
; drawing code paint on three different surfaces.
draw_seg dw 0A000h          ; segment every primitive draws into (Module 5 changes this)

; ---------- video_init: enter mode 13h and load our palette ----------
; Switch to VGA mode 13h and load our palette. BIOS clears the screen as part of the mode change.
; Input  : none.   Output : none.   Preserves all registers.
video_init:
    push ax
    mov  ax, 0013h          ; BIOS: set video mode 13h (320x200x256)
    int  10h
    call set_palette            ; load our 16 colours (otherwise mode 13h shows the default BIOS palette)
    pop  ax
    ret

; ---------- video_exit: back to text mode ----------
; Return to the normal 80x25 text mode (BIOS mode 3) so DOS has a readable screen again.
; Input  : none.   Output : none.   Preserves all registers.
video_exit:
    push ax
    mov  ax, 0003h          ; BIOS: set video mode 3 (80x25 text)
    int  10h
    pop  ax
    ret

; ---------- set_palette: send the palette table to the VGA DAC ----------
; Program the VGA DAC (the chip that turns palette numbers into colours) with the 16 colours in "palette".
; How    : write the starting colour number to port 3C8h, then write R,G,B bytes one after another to
;          port 3C9h; the DAC moves to the next colour by itself after every third byte.
;          Each component is 6 bits (0-63).
; Input  : none (reads the palette table).   Output : none.   Preserves all registers.
set_palette:
    push ax
    push cx
    push dx
    push si
    mov  si, palette
    mov  dx, 3C8h           ; DAC write-index port
    xor  al, al             ; start at colour 0
    out  dx, al
    inc  dx                 ; 3C9h = DAC data port
    mov  cx, PAL_COLOURS*3  ; 3 bytes (R,G,B) per colour
.next:
    lodsb                   ; AL = next table byte
    out  dx, al
    loop .next                  ; repeat for all 48 bytes (16 colours x R,G,B)
    pop  si
    pop  dx
    pop  cx
    pop  ax
    ret

; ---------- put_pixel(x, y, colour) ----------
; Plot ONE pixel, with clipping.
; Stack  : push x, push y, push colour, call  ->  colour [bp+4], y [bp+6], x [bp+8]   (RET 6)
; Clip   : x >= 320 or y >= 200 is ignored. The comparisons are UNSIGNED, so a negative coordinate
;          (a huge unsigned number) is rejected by the same test.
; Math   : offset = y * 320 + x (MUL by 320; MUL clobbers DX, which is why DX is saved).
; Draws into the segment named by draw_seg.   Preserves all registers.
put_pixel:
    push bp
    mov  bp, sp
    push ax
    push bx
    push dx
    push di
    push es
    mov  ax, [bp+8]         ; x
    cmp  ax, SCREEN_W
    jae  .done              ; unsigned compare: rejects negative x and x >= 320
    mov  bx, [bp+6]         ; y
    cmp  bx, SCREEN_H
    jae  .done
    mov  ax, bx                 ; AX = y, about to be multiplied by 320
    mov  dx, SCREEN_W
    mul  dx                 ; AX = y * 320 (DX is clobbered, so it was saved)
    add  ax, [bp+8]         ; + x
    mov  di, ax
    mov  es, [draw_seg]
    mov  al, [bp+4]         ; colour
    mov  [es:di], al
.done:
    pop  es
    pop  di
    pop  dx
    pop  bx
    pop  ax
    pop  bp
    ret  6

; ---------- fill_rect(x, y, w, h, colour) ----------
; No clipping: the caller must keep the rectangle on screen.
; Fill a rectangle with one colour, one row at a time using REP STOSB.
; Stack  : push x, y, w, h, colour  ->  colour [bp+4], h [bp+6], w [bp+8], y [bp+10], x [bp+12]  (RET 10)
; Clip   : NONE. The caller must keep the whole rectangle on screen (it is used for fixed boxes only).
; Method : compute the offset of the top-left pixel once, then for each of the h rows store w bytes and
;          step down by 320.
; Preserves all registers.
fill_rect:
    push bp
    mov  bp, sp
    push ax
    push cx
    push dx
    push di
    push es
    mov  dx, [bp+6]         ; h = rows left to draw
    or   dx, dx
    jz   .done              ; height 0: nothing to draw
    mov  ax, [bp+10]        ; y
    mov  cx, SCREEN_W
    mul  cx                 ; AX = y * 320 (DX clobbered, reloaded below)
    add  ax, [bp+12]        ; + x
    mov  di, ax             ; DI = offset of the top-left pixel
    mov  es, [draw_seg]
    mov  al, [bp+4]         ; colour
    mov  dx, [bp+6]         ; reload row counter
.row:
    mov  cx, [bp+8]         ; width
    push di                     ; remember where this row started
    rep  stosb              ; fill one row of the rectangle
    pop  di                     ; back to the start of the row ...
    add  di, SCREEN_W       ; move down one row
    dec  dx                     ; one row fewer to draw
    jnz  .row                   ; more rows left
.done:
    pop  es
    pop  di
    pop  dx
    pop  cx
    pop  ax
    pop  bp
    ret  10

; ---------- wait_vsync: wait for the start of the vertical retrace ----------
; Copying the frame to the screen right after this avoids tearing.
; Wait until the monitor starts a new vertical retrace, so the following buffer copy does not tear.
; Port 3DAh bit 3 is 1 while the retrace is in progress. Two loops: first wait for any retrace that is
; already running to END, then wait for the next one to BEGIN (otherwise we might join it half-way through).
; Input  : none.   Output : none.   Preserves all registers.
wait_vsync:
    push ax
    push dx
    mov  dx, 3DAh           ; VGA input status register
.in_retrace:
    in   al, dx
    test al, 8              ; bit 3 = retrace in progress
    jnz  .in_retrace        ; let a retrace that is already running finish
.wait_start:
    in   al, dx
    test al, 8
    jz   .wait_start        ; wait for the next one to begin
    pop  dx
    pop  ax
    ret

; ---------- palette: R,G,B per colour, each 0-63 ----------
; The 16-colour palette: R,G,B per colour, each 0-63 (6 bits). Entry n here is the colour COL_xxx = n
; from consts.inc. Colour 0 (black) doubles as "transparent" in sprites.
palette:
    db  0,  0,  0           ; 0 black (transparent in sprites)
    db 21, 40, 63           ; 1 sky
    db 58,  8,  8           ; 2 red
    db 40, 22,  6           ; 3 brown
    db 63, 50, 40           ; 4 skin
    db  6, 45,  8           ; 5 green
    db 63, 56,  8           ; 6 yellow
    db 63, 63, 63           ; 7 white
    db 10, 14, 50           ; 8 blue
    db 63, 40,  0           ; 9 orange (? blocks)
    db 45, 18,  8           ; 10 brick red
    db 34, 34, 34           ; 11 gray
    db 18,  8,  2           ; 12 dark brown (outlines)
    db  1, 22,  3           ; 13 dark green (outlines)
    db 30, 60, 28           ; 14 light green (highlights)
    db 14, 14, 14           ; 15 dark gray
