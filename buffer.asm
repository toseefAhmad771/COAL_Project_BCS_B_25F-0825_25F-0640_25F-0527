; buffer.asm - Module 5: off-screen frame buffer
;
; Every frame is drawn into a 64000-byte buffer in its own memory block, then
; copied to video memory in one go. The player never sees a half-drawn frame.

; WHY A BUFFER: if we drew straight into video memory the monitor could show a half-drawn frame (flicker).
; Instead the whole frame is built in ordinary RAM and then copied to the screen in one fast REP MOVSW.
; buf_seg is the SEGMENT of that RAM block. Offset 0 of buf_seg is the top-left pixel, same layout as the
; screen (y * 320 + x). 0 means "not allocated yet".
buf_seg dw 0                ; segment of the buffer, filled in by buf_alloc

; ---------- buf_alloc: ask DOS for the buffer; CF = 1 if it fails ----------
; A .COM owns all free memory when it starts, so it must give most of it back
; before DOS can hand out a new block.
; Get 64000 bytes of memory from DOS for the frame buffer.
; Why two DOS calls: a .COM program is given ALL free memory when it starts, so DOS has nothing left
; to hand out. We first SHRINK our own block (function 4Ah, ES = our PSP segment, BX = new size in
; paragraphs; 1000h paragraphs = 64 KB is enough for code + data + stack), then ALLOCATE (function 48h,
; BX = paragraphs wanted) which returns the new block's segment in AX.
; Output : CF = 0 and buf_seg / draw_seg set on success;  CF = 1 on failure.
;          From now on every drawing routine draws into the buffer, not the screen.
; Preserves AX and BX (POP does not touch the carry flag, so the result survives).
buf_alloc:
    push ax
    push bx
    mov  bx, 1000h          ; keep 64 KB (4096 paragraphs) for the program
    mov  ah, 4Ah            ; DOS: resize memory block (ES = our PSP segment)
    int  21h
    jc   .fail
    mov  bx, BUF_PARAS      ; 4000 paragraphs = 64000 bytes
    mov  ah, 48h            ; DOS: allocate memory block -> AX = its segment
    int  21h
    jc   .fail
    mov  [buf_seg], ax          ; DOS returned the new block's segment in AX
    mov  [draw_seg], ax     ; from now on every primitive draws into the buffer
    clc
    jmp  .out                   ; success: CF is already clear
.fail:
    stc
.out:
    pop  bx
    pop  ax                 ; POP leaves the carry flag alone
    ret

; ---------- buf_free: give the buffer back to DOS ----------
; Give the frame buffer back to DOS (function 49h, ES = the block's segment).
; Safe to call even if buf_alloc never succeeded (buf_seg is 0 then).   Preserves all registers.
buf_free:
    push ax
    push es
    mov  ax, [buf_seg]
    or   ax, ax
    jz   .done              ; never allocated
    mov  es, ax
    mov  ah, 49h            ; DOS: free memory block at ES
    int  21h
.done:
    pop  es
    pop  ax
    ret

; ---------- buf_clear: sky over the 192 playable rows ----------
; The bottom 8 rows of the screen are never copied to video memory (see buf_present),
; so they stay black and need no clearing.
; Start of every frame: paint the playable area with sky colour.
; Method : REP STOSW writes one WORD per step, so one step paints two pixels. COL_SKY*257 puts the colour
;          in both bytes of the word (257 = 0101h). 192 rows * 320 / 2 = 30720 steps.
; The bottom 8 rows are never copied to the screen (see buf_present) so they need no clearing.
; Preserves all registers.
buf_clear:
    push ax
    push cx
    push di
    push es
    mov  es, [buf_seg]          ; ES:DI = start of the frame buffer
    xor  di, di
    mov  ax, COL_SKY*257            ; two sky pixels per word (colour in both bytes)
    mov  cx, PLAY_H*SCREEN_W/2      ; 192 rows, two pixels per STOSW
    rep  stosw
    pop  es
    pop  di
    pop  cx
    pop  ax
    ret

; ---------- buf_present: copy the finished frame to video memory (the top 192 rows) ----------
; Copy the finished frame to video memory.
; Method : wait for vertical retrace, then REP MOVSW copies 192 rows (DS:SI = buffer -> ES:DI = A000:0000).
; DS is changed to read the buffer, so it is saved and restored: everything else in a .COM assumes DS = CS.
; The last 8 screen rows (192..199) are never written, so they stay black.
; Preserves all registers.
buf_present:
    push ax
    push cx
    push si
    push di
    push ds
    push es
    call wait_vsync             ; sync with the monitor so the copy does not tear
    mov  ax, [buf_seg]
    mov  ds, ax                     ; source = buffer
    xor  si, si
    mov  ax, 0A000h
    mov  es, ax                     ; destination = video memory
    xor  di, di
    mov  cx, PLAY_H*SCREEN_W/2      ; 192 rows as words; the black strip below is left alone
    rep  movsw
    pop  es
    pop  ds                         ; DS must be put back: a .COM relies on DS = CS
    pop  di
    pop  si
    pop  cx
    pop  ax
    ret
