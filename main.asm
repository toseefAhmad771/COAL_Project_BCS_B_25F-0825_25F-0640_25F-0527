; main.asm - Module 1 skeleton, now with Module 2 video
; =============================================================================
; READER'S GUIDE TO THE WHOLE PROJECT  (Super Mario Engine - NASM, 16-bit real mode, .COM)
; =============================================================================
; BUILD   nasm -f bin main.asm -o mario.com       (build.bat does this, then runs MARIO.COM in DOSBox)
;
; LAYOUT  This is the only file NASM is given. It %includes every other file, so the result is ONE flat
;         segment: CS = DS = ES = SS, with code and data mixed together. ORG 100h because DOS places a
;         256-byte PSP (Program Segment Prefix) at offset 0 of a .COM program.
;
; FLOW    start -> buf_alloc -> init -> game_loop -> cleanup -> DOS exit
;         game_loop runs this once per frame (manual 5.13):
;             wait_tick -> state_update (1..4 times) -> state_draw -> buf_present
;
; FILES   (module number in brackets)
;         consts.inc    [all]    constants only, produces no bytes
;         video.asm     [2]      mode 13h, palette, put_pixel, fill_rect, wait_vsync
;         sprites.asm   [4]      draw_sprite and ALL the picture data
;         level.asm     [3]      level map, get_tile / set_tile, draw_tile, draw_map
;         buffer.asm    [5]      off-screen 64000-byte frame buffer
;         keyboard.asm  [7]      INT 09h handler, key_down / key_press tables
;         timer.asm     [8]      INT 08h handler, 30 Hz tick, level clock
;         player.asm    [9, 6]   Mario's physics and the camera
;         collide.asm   [10]     tile and rectangle collision tests
;         enemies.asm   [11]     Goombas, Koopas, shells
;         blocks.asm    [12]     ? blocks, bricks, free coins, mushroom
;         stats.asm     [13]     score, coins, lives, health rules
;         font.asm      [13]     8x8 letter pictures (data only)
;         hud.asm       [13]     text and number drawing, the HUD strip
;         states.asm    [14,15]  state machine, screens, restart, win/lose, exit
;
; CALLING CONVENTION (the same in every file)
;         * Arguments are PUSHed left to right, then CALL. Inside the procedure BP = SP, so the LAST
;           argument pushed is at [bp+4], the one before it at [bp+6], and so on (2 bytes each;
;           [bp+2] is the return address and [bp+0] the saved BP).
;         * The procedure ends with RET n (n = bytes of arguments), so the caller never cleans the stack.
;         * A result comes back in AX (or in the carry flag, or in a variable - each header says which).
;         * A procedure preserves every register it does not use to return a result.
;         * A few small helpers take their arguments in registers instead (move_axis, the en_* and mush_*
;           procedures). Their headers say "register call".
;
; NAMES   A label without a leading dot is a global procedure or variable. A label that starts with "."
;         is local to the global label above it (so many procedures can each have their own ".done").
;         All pointers are 16-bit offsets inside the one segment.
; =============================================================================
cpu 186                     ; 16-bit x86 (allows push immediate)
org 100h                    ; .COM files are loaded at offset 100h

    jmp start               ; hop over includes/data to the entry point

%include "consts.inc"
%include "video.asm"
%include "sprites.asm"
%include "level.asm"
%include "buffer.asm"
%include "keyboard.asm"
%include "timer.asm"
%include "player.asm"
%include "collide.asm"
%include "enemies.asm"
%include "blocks.asm"
%include "stats.asm"
%include "font.asm"
%include "hud.asm"
%include "states.asm"

; Program entry point (the JMP at offset 100h lands here).
; The order is deliberate: ask DOS for the frame buffer FIRST, while nothing is hooked yet, so a failure
; needs no clean-up. Then init hooks the keyboard and the timer, game_loop plays, and cleanup ALWAYS
; undoes the hooks before returning to DOS.
; Output : DOS terminate (AH=4Ch) with return code 0, or 1 if there was no memory.
start:
    cld                     ; string instructions count upward from now on
    call buf_alloc          ; before anything is installed, so failing here needs no cleanup
    jc   no_memory              ; CF=1: DOS refused the 64000-byte buffer -> print the error and quit
    call init                   ; hook keyboard + timer, set video mode, build the title screen
    call game_loop              ; plays until the "running" flag is cleared
    call cleanup            ; always reached: game_loop only returns when running = 0
    mov  ax, 4C00h          ; DOS: terminate program, return code 0
    int  21h                    ; DOS function 4Ch: terminate the program

; Error exit: buf_alloc failed. Nothing was hooked, so we only print a message and quit with code 1.
no_memory:
    mov  dx, msg_nomem          ; DS:DX -> text that ends with "$"
    mov  ah, 09h                ; DOS function 09h: print the "$"-terminated string at DS:DX
    int  21h                    ; print it
    mov  ax, 4C01h          ; return code 1 = error
    int  21h                    ; terminate, return code 1

; ---------- INIT: set everything up ----------
; Set up everything the game needs, in an order that matches cleanup (which undoes it in reverse).
; Input  : none.
; Output : none. After this the keyboard and timer interrupts are OURS and the title screen is ready.
; Note   : kb_install and tm_install change interrupt vectors, so cleanup MUST run before the program ends,
;          otherwise DOSBox keeps calling code that no longer exists and locks up.
init:
    call video_init             ; mode 13h (320x200x256) + our 16-colour palette (video.asm)
    call kb_install         ; from here on the keyboard is ours: cleanup MUST undo it
    call hud_init           ; the HUD strip draws itself on the first frame
    call tm_install         ; also ours from here on: cleanup MUST undo it
    call go_title           ; the game starts on the title screen (also sets up the level behind it)
    ret

; ---------- LOOP: one drawn frame per pass, but always 30 game updates per second ----------
steps dw 0                  ; updates still to run for this frame
; The heart of the program: one pass = one DRAWN frame.
;   1. wait_tick sleeps until the 30 Hz timer ticked, and returns in AX how many ticks passed (1 normally).
;   2. state_update is run that many times, so game speed stays at 30 updates/s even when drawing is slow
;      (wait_tick caps it at MAX_STEPS = 4 so a very slow machine cannot spiral).
;   3. state_draw draws the current state into the off-screen buffer, buf_present copies it to the screen.
; Variable steps : updates still owed for this frame (kept in memory, not in a register, so the count
;                  survives all the calls made by state_update).
; Returns only when "running" is 0 (set by go_exit in states.asm).
game_loop:
.frame:
    call wait_tick          ; 5.13 step 1. AX = ticks that passed (1 normally, more if drawing was slow)
    mov  [steps], ax            ; steps = number of 30 Hz updates owed for this frame
.update:
    call state_update       ; steps 2-8 for the current state (states.asm)
    dec  word [steps]           ; one update done
    jnz  .update                ; still owed more (slow machine)? update again before drawing
    call state_draw         ; steps 9-10: draw the current state into the buffer ...
    call buf_present        ; ... and copy it to the screen
    cmp  byte [running], 0      ; go_exit (states.asm) clears this flag
    jne  .frame                 ; still running: next frame
    ret

; ---------- CLEANUP: undo everything init did ----------
; Undo everything init did, in REVERSE order: timer, keyboard, frame buffer, video mode.
; Input  : none.   Output : none; AX and DX are preserved (the DOS print call changes them).
; The text-mode switch comes before the goodbye message so the message is actually visible.
cleanup:
    push ax
    push dx
    call tm_uninstall       ; first: timer back to normal speed and handler back to the BIOS
    call kb_uninstall       ; then the keyboard
    call buf_free               ; give the 64000-byte frame buffer back to DOS
    call video_exit         ; back to text mode first, so the message is visible
    mov  dx, msg_bye
    mov  ah, 09h            ; DOS: print '$'-terminated string
    int  21h
    pop  dx
    pop  ax
    ret

; ---------- data ----------
; DATA
;   running   : game_loop keeps going while this byte is non-zero.
;   msg_nomem : printed when the buffer allocation fails.   msg_bye : printed after a clean exit.
;   DOS function 09h prints up to a '$' character; 0Dh,0Ah is carriage return + line feed.
running  db 1
msg_nomem db 'Not enough memory for the frame buffer', 0Dh, 0Ah, '$'
msg_bye  db 'Mario engine: clean exit', 0Dh, 0Ah, '$'
