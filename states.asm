; states.asm - Module 14 (game states, screens, menus) and Module 15 (win, lose, restart, exit)
;
; THE WHOLE MODULE IN SIX LINES:
;   1. One byte, state, says which part of the game is running (TITLE, PLAYING, PAUSED, DYING,
;      LIFELOST, WIN, COMPLETE, GAMEOVER, EXIT). It is the ONLY thing that decides what happens.
;   2. state_update and state_draw look at it and call the right procedure from a table of
;      addresses (a "jump table"): the state number times 2 is the position in the table.
;   3. Changing state is just writing a new number (plus any set-up the new state needs).
;      Every change calls key_flush, so a key pressed in one state is never mistaken for a press in the next.
;   4. PLAYING runs the steps of manual 5.13. The other states run only what they need: PAUSED and
;      DYING/WIN/LIFELOST do not call clock_step, so the clock and the enemies stand still.
;   5. start_level puts EVERYTHING back (map, enemies, mushroom, Mario, clock, camera). It is the
;      one restart procedure: used for a new game and after every lost life.
;   6. EXIT only clears the running flag; the loop ends and cleanup restores the keyboard, the timer
;      and the screen, so DOS gets a clean machine back.

state       db ST_TITLE
menu_sel    db 0            ; 0 = START GAME, 1 = EXIT
state_timer dw 0            ; ticks left in DYING / LIFELOST / WIN waits
win_phase   db 0            ; 0 sliding down the pole, 1 time turning into points, 2 waiting
win_tick    db 0
flag_row    dw 0            ; map row where Mario's feet touched the pole
flag_y      dw FLAG_TOP_Y   ; screen y of the flag cloth's top row; grows while the flag comes down
flag_widths db 2, 4, 6, 8, 8, 6, 4, 2   ; width of each of the 8 cloth rows (a triangle pointing left)

flag_points dw 5000, 4000, 2000, 1000, 800, 400, 200, 100   ; pole rows 2..9: the higher, the more

; JUMP TABLES: one word per state, in the same order as the ST_xxx constants. state_update and state_draw
; compute  state * 2  and make an indirect call through the table (CALL WORD [table+bx]).
; Adding a state = a new constant, a new entry in BOTH tables, and the two procedures.
; Notice that DYING, WIN and PLAYING share the same drawing procedure (drw_world), as does COMPLETE/GAMEOVER
; sharing one update procedure. flag_points / flag_widths / flag_y are explained in begin_win / flag_draw.
update_table dw upd_title, upd_play, upd_pause, upd_dying, upd_lifelost, upd_win, upd_complete, upd_gameover, upd_exit
draw_table   dw drw_title, drw_world, drw_pause, drw_world, drw_lifelost, drw_world, drw_complete, drw_gameover, drw_exit

; SCREEN TEXTS (zero-ended; only capitals, digits and a few signs exist in the font).
t_title   db 'SUPER MARIO ENGINE', 0
t_world   db 'WORLD 1-1', 0
t_start   db 'START GAME', 0
t_exit    db 'EXIT', 0
t_help1   db 'ARROWS MOVE   SPACE JUMP', 0
t_help2   db 'SHIFT RUN   P PAUSE', 0
t_help3   db 'UP DOWN ENTER FOR THE MENU', 0
t_paused  db 'PAUSED', 0
t_lifelost db 'LIFE LOST', 0
t_gameover db 'GAME OVER', 0
t_complete db 'LEVEL COMPLETE', 0
t_press   db 'PRESS ENTER', 0
t_marker  db '>', 0

; ================= the dispatcher =================

; ---------- state_update: run one update of the current state ----------
; Run ONE update of whatever state the game is in.  Input/Output : none.  Preserves all registers.
; BL = state (BH = 0), shifted left once because each table entry is a word, then an INDIRECT CALL through
; update_table. This is the state machine's dispatcher.
state_update:
    push bx
    mov  bl, [state]
    xor  bh, bh
    shl  bx, 1                      ; each table entry is a word
    call word [update_table+bx]     ; indirect call through the table
    pop  bx
    ret

; ---------- state_draw: draw one frame of the current state (into the buffer) ----------
; Draw one frame of the current state into the buffer; same dispatch through draw_table.
state_draw:
    push bx
    mov  bl, [state]
    xor  bh, bh
    shl  bx, 1
    call word [draw_table+bx]
    pop  bx
    ret

; ================= changing state =================

; ---------- start_level: put the whole level back as it was at the start (Module 15) ----------
; THE one restart procedure (Module 15), used for a new game AND after every lost life.
; Puts EVERYTHING back: working map, enemies (+ stomp chain, invulnerability), no mushroom, Mario at the
; start, the 300 s clock, camera at 0, the flag back at the top of the pole, and no pending key presses.
; Does NOT reset score, coins or lives (that is new_game_stats, so a lost life keeps your points).
start_level:
    call reset_map                  ; blocks, bricks and coins come back
    call en_reset                   ; enemies, stomp chain, protection
    call items_reset                ; no mushroom
    call player_reset               ; Small Mario at the start
    call clock_reset                ; 300 seconds
    mov  word [camera_x], 0
    mov  word [flag_y], FLAG_TOP_Y  ; the flag goes back up the pole
    call key_flush
    ret

; ---------- go_title: back to the title screen ----------
; Go to the title screen: state = TITLE, menu on START GAME, brand-new stats, and a fresh level to show behind
; the menu (start_level). Used at the start of the program and whenever Esc / Enter leaves a screen.
go_title:
    mov  byte [state], ST_TITLE
    mov  byte [menu_sel], 0
    call new_game_stats             ; the next game starts from nothing
    call start_level                ; the title shows the start of the level
    ret

; ---------- new_game: START GAME was chosen ----------
; START GAME was chosen: reset the stats and the level, then state = PLAYING.
new_game:
    call new_game_stats
    call start_level
    mov  byte [state], ST_PLAYING
    ret

; ---------- go_exit: leave the game ----------
; Leave the game: state = EXIT and running = 0. game_loop then finishes its frame and returns, and cleanup
; restores keyboard, timer, memory and text mode.
go_exit:
    mov  byte [state], ST_EXIT
    mov  byte [running], 0          ; the main loop ends, cleanup does the rest
    ret

; ================= TITLE =================
; TITLE state, one update.   Down/Up change the menu selection, Enter confirms it (START GAME -> new_game,
; EXIT -> go_exit), Esc leaves the game directly. key_hit reports each press once.
upd_title:
    push ax
    push SC_DOWN
    call key_hit
    or   ax, ax
    jz   .not_down
    mov  byte [menu_sel], 1
.not_down:
    push SC_UP
    call key_hit
    or   ax, ax
    jz   .not_up
    mov  byte [menu_sel], 0
.not_up:
    push SC_ESC
    call key_hit
    or   ax, ax
    jz   .not_esc
    call go_exit                    ; Esc on the title screen leaves the game
    jmp  .done
.not_esc:
    push SC_ENTER
    call key_hit
    or   ax, ax
    jz   .done
    cmp  byte [menu_sel], 0
    jne  .exit
    call new_game               ; START GAME chosen
    jmp  .done
.exit:
    call go_exit
.done:
    pop  ax
    ret

; ================= PLAYING =================
; PLAYING state, one update. P -> pause, Esc -> back to the title; otherwise run the frame steps of
; manual 5.13 in order (step numbers refer to that list):
;   3 player_update   4 en_update, mush_update   5 en_resolve, blocks_update, coins_collect, mush_collect
;   6 clock_step      6-7 health_update          8 camera_update   7 flag_touched / player_dead checks
; At the end: flag touched -> begin_win;  player_dead -> begin_dying.
upd_play:
    push ax
    push SC_P
    call key_hit
    or   ax, ax
    jz   .not_p
    mov  byte [state], ST_PAUSED
    call key_flush
    jmp  .done
.not_p:
    push SC_ESC
    call key_hit
    or   ax, ax
    jz   .run
    call go_title                   ; Esc during play: back to the title
    jmp  .done
.run:
    call player_update              ; step 3
    call en_update                  ; step 4
    call mush_update
    call en_resolve                 ; step 5
    call blocks_update
    call coins_collect
    call mush_collect
    call clock_step                 ; step 6
    call health_update              ; steps 6-7
    call camera_update              ; step 8
    call flag_touched               ; step 7: did Mario reach the flag pole?
    or   ax, ax
    jz   .no_flag
    call begin_win
    jmp  .done
.no_flag:
    cmp  byte [player_dead], 0
    je   .done
    call begin_dying
.done:
    pop  ax
    ret

; ---------- flag_touched: AX = 1 if Mario's body overlaps a flag pole tile (flag_row = his feet row) ----------
; Is Mario's body overlapping a flag-pole tile?
; Output : AX = 1 / 0.  If 1, flag_row = the map row of his FEET at that moment (this decides the points).
; Scans every map cell his hitbox covers (columns SI..DI, rows DX..BX), like coins_collect.
; Preserves everything except AX.
flag_touched:
    push bx
    push cx
    push dx
    push si
    push di
    mov  si, [mx_hi]
    add  si, HB_LEFT
    shr  si, 4                      ; left column of his body
    mov  di, [mx_hi]
    add  di, HB_RIGHT
    shr  di, 4                      ; right column
    mov  dx, [my_hi]
    or   dx, dx
    jns  .top_ok
    xor  dx, dx                     ; head above the picture (negative y): start at row 0
.top_ok:
    shr  dx, 4                      ; top row
    mov  bx, [my_hi]
    add  bx, [player_h]
    dec  bx
    shr  bx, 4                      ; bottom row (his feet)
.row:
    mov  cx, si
.col:
    push cx
    push dx
    call get_tile
    cmp  ax, T_FLAG
    je   .yes
    inc  cx
    cmp  cx, di
    jbe  .col
    inc  dx
    cmp  dx, bx
    jbe  .row
    xor  ax, ax
    jmp  .out
.yes:
    mov  [flag_row], bx
    mov  ax, 1
.out:
    pop  di
    pop  si
    pop  dx
    pop  cx
    pop  bx
    ret

; ================= PAUSED =================
; PAUSED state: P resumes (PLAYING), Esc returns to the title. Nothing else is updated, so the whole game
; (clock included) stands still and carries on exactly where it was.
upd_pause:
    push ax
    push SC_P
    call key_hit
    or   ax, ax
    jz   .not_p
    mov  byte [state], ST_PLAYING   ; nothing was updated while paused, so everything carries on exactly
    call key_flush
    jmp  .done
.not_p:
    push SC_ESC
    call key_hit
    or   ax, ax
    jz   .done
    call go_title
.done:
    pop  ax
    ret

; ================= DYING (the 1.5 second drop) =================
; Mario just died (player_dead): state = DYING for DEATH_TICKS = 45 updates (1.5 s).
; Stop sideways motion, give a little hop (DEATH_JUMP), clear invulnerability, flush the keys.
begin_dying:
    mov  byte [state], ST_DYING
    mov  word [state_timer], DEATH_TICKS
    mov  word [vx], 0
    mov  word [vy], DEATH_JUMP      ; a hop up first ...
    mov  word [invuln], 0
    call key_flush
    ret

; DYING state: gravity pulls Mario down THROUGH the floor (move_axis without collisions) until the timer ends.
; Enemies and the clock are not updated, so they freeze. At the end lose_life: lives left -> LIFELOST
; (2 s), none left -> GAMEOVER.
upd_dying:
    push ax
    push si
    mov  ax, [vy]                   ; ... then gravity pulls him down through everything
    add  ax, GRAVITY
    cmp  ax, MAX_FALL
    jle  .speed_ok
    mov  ax, MAX_FALL
.speed_ok:
    mov  [vy], ax
    mov  si, my_lo
    call move_axis                  ; no collisions: he falls out of the picture
    dec  word [state_timer]
    jnz  .done                      ; enemies and the clock are not updated: they are frozen
    call lose_life                  ; AX = lives left
    or   ax, ax
    jz   .game_over
    mov  byte [state], ST_LIFELOST
    mov  word [state_timer], LIFELOST_TICKS
    call key_flush
    jmp  .done
.game_over:
    mov  byte [state], ST_GAMEOVER
    call key_flush
.done:
    pop  si
    pop  ax
    ret

; ================= LIFE LOST (2 seconds, then the level starts again) =================
; LIFELOST state: the black screen is shown for LIFELOST_TICKS = 60 updates (2 s) or until Enter skips it
; (state_timer is set to 1 so the next decrement reaches 0). Then start_level and back to PLAYING;
; score and coins are kept.
upd_lifelost:
    push ax
    push SC_ENTER
    call key_hit
    or   ax, ax
    jz   .wait
    mov  word [state_timer], 1      ; Enter skips the wait
.wait:
    dec  word [state_timer]
    jnz  .done
    call start_level                ; a fresh level, but the score and coins stay
    mov  byte [state], ST_PLAYING
.done:
    pop  ax
    ret

; ================= WIN: slide down the pole, time becomes points =================
; Mario touched the flag pole.
; Score for the height he grabbed it: flag_row (his feet row) clamped to 2..9, minus 2, times 2 = index into
; flag_points (5000 at the top ... 100 near the ground). Then state = WIN, Mario clings to the pole
; (x = POLE_X, no speed, facing right), invulnerability cleared. The clock is NOT stepped any more.
begin_win:
    push ax
    push bx
    mov  bx, [flag_row]             ; the higher he grabbed the pole, the more points (rows 2..9)
    cmp  bx, 2
    jae  .not_above
    mov  bx, 2
.not_above:
    cmp  bx, 9
    jbe  .row_ok
    mov  bx, 9
.row_ok:
    sub  bx, 2
    shl  bx, 1
    push word [flag_points+bx]
    call add_score
    mov  byte [state], ST_WIN
    mov  byte [win_phase], 0
    mov  byte [win_tick], 0
    mov  word [mx_hi], POLE_X       ; he holds on to the pole
    mov  word [mx_lo], 0
    mov  word [vx], 0
    mov  word [vy], 0
    mov  byte [facing], 0
    mov  word [invuln], 0
    call key_flush              ; no stray key press into the win sequence
    pop  bx
    pop  ax
    ret

; ---------- flag_lower: move the flag cloth down the pole, stop at the bottom ----------
; Move the flag cloth down the pole by SLIDE_SPEED pixels per update and stop at FLAG_STOP_Y (cloth bottom
; resting on the ground). Moving the flag is just a bigger flag_y.
flag_lower:
    cmp  word [flag_y], FLAG_STOP_Y
    jge  .done                      ; already at the bottom
    add  word [flag_y], SLIDE_SPEED
    cmp  word [flag_y], FLAG_STOP_Y
    jle  .done
    mov  word [flag_y], FLAG_STOP_Y ; do not go past the ground
.done:
    ret

; ---------- flag_draw: paint the cloth straight into the buffer, one row at a time ----------
; DI = y*320 + x is the pixel offset in the buffer. DI starts just right of the cloth (at the pole).
; Each row: step DI left by the row's width, STOSB that many pixels (DI comes back to the pole),
; then ADD DI,320 to drop one row. Moving the flag down is only a bigger flag_y.
; Paint the white flag cloth (a triangle pointing left, 8 rows with widths from flag_widths) next to the pole.
; It writes straight into the buffer instead of using a sprite: a direct use of address arithmetic and STOSB.
; Skipped when the pole is off screen.   Preserves all registers.
flag_draw:
    push ax
    push bx
    push cx
    push dx
    push di
    push es
    mov  ax, POLE_X+7
    sub  ax, [camera_x]             ; AX = screen x of the pole's left edge
    cmp  ax, SCREEN_W
    ja   .done                      ; pole not on screen (unsigned: also catches negative)
    mov  es, [draw_seg]
    mov  di, [flag_y]
    mov  dx, di
    shl  di, 8
    shl  dx, 6
    add  di, dx                     ; DI = flag_y * 320 (256y + 64y)
    add  di, ax                     ; DI = first row, just right of the cloth
    mov  al, COL_WHITE
    xor  bx, bx                     ; BX = cloth row 0..7
    cld
.row:
    mov  cl, [flag_widths+bx]       ; table lookup: this row's width
    xor  ch, ch
    sub  di, cx                     ; step left to where the row starts
    rep  stosb                      ; paint CX pixels; DI ends back at the pole
    add  di, SCREEN_W               ; down one screen row
    inc  bx
    cmp  bx, FLAG_ROWS
    jb   .row
.done:
    pop  es
    pop  di
    pop  dx
    pop  cx
    pop  bx
    pop  ax
    ret

; WIN state, one update. The flag is lowered every update, and the win runs in three phases (win_phase):
;   0  Mario slides down the pole SLIDE_SPEED px per update until his feet reach y = 160 (the ground);
;   1  every BONUS_EVERY updates one second of time_left becomes PTS_PER_SEC (50) points, until time_left = 0;
;   2  wait WIN_WAIT = 45 updates, then state = COMPLETE.
upd_win:
    push ax
    call flag_lower                 ; the flag comes down the pole while the win runs
    cmp  byte [win_phase], 0
    jne  .not_slide
    add  word [my_hi], SLIDE_SPEED  ; slide down
    mov  ax, [my_hi]
    add  ax, [player_h]
    cmp  ax, 160                    ; feet reached the ground?
    jl   .done
    mov  ax, 160
    sub  ax, [player_h]
    mov  [my_hi], ax
    mov  byte [win_phase], 1
    mov  byte [win_tick], 0
    jmp  .done
.not_slide:
    cmp  byte [win_phase], 1
    jne  .waiting
    inc  byte [win_tick]
    cmp  byte [win_tick], BONUS_EVERY
    jb   .done
    mov  byte [win_tick], 0
    cmp  word [time_left], 0
    je   .bonus_done
    dec  word [time_left]           ; one second of time ...
    push PTS_PER_SEC
    call add_score                  ; ... becomes 50 points
    jmp  .done
.bonus_done:
    mov  byte [win_phase], 2
    mov  word [state_timer], WIN_WAIT
    jmp  .done
.waiting:
    dec  word [state_timer]
    jnz  .done
    mov  byte [state], ST_COMPLETE
    call key_flush
.done:
    pop  ax
    ret

; ================= LEVEL COMPLETE, GAME OVER, EXIT =================
; LEVEL COMPLETE and GAME OVER share this one update (two labels on the same code): Enter or Esc returns
; to the title screen (go_title).
upd_complete:
upd_gameover:
    push ax
    push SC_ENTER
    call key_hit
    or   ax, ax
    jnz  .leave
    push SC_ESC
    call key_hit
    or   ax, ax
    jz   .done
.leave:
    call go_title
.done:
    pop  ax
    ret

; EXIT state: nothing left to do, the main loop is already ending.
upd_exit:
    ret

; ================= drawing =================

; ---------- screen_black: the whole picture black (for the plain screens) ----------
; Fill the playable area (192 rows) of the buffer with colour 0 for the plain screens.   Preserves all registers.
screen_black:
    push ax
    push cx
    push di
    push es
    mov  es, [draw_seg]
    xor  di, di
    xor  ax, ax
    mov  cx, PLAY_H*SCREEN_W/2
    rep  stosw
    pop  es
    pop  di
    pop  cx
    pop  ax
    ret

; ---------- draw_text_center(string, y, colour): text centred on the 320 pixel wide screen ----------
; Draw a string horizontally centred.
; Stack  : push string, y, colour, call  ->  colour [bp+4], y [bp+6], string [bp+8]   (RET 6)
; Method : count the characters (walk to the 0 byte), width = count * 8, x = (320 - width) / 2.
; Preserves all registers.
draw_text_center:
    push bp
    mov  bp, sp
    push ax
    push bx
    mov  bx, [bp+8]                 ; string
    xor  ax, ax                     ; AX = its length
.len:
    cmp  byte [bx], 0
    je   .got
    inc  bx
    inc  ax
    jmp  .len
.got:
    shl  ax, 3                      ; 8 pixels per letter
    neg  ax
    add  ax, SCREEN_W
    shr  ax, 1                      ; x = (320 - width) / 2
    push word [bp+8]
    push ax
    push word [bp+6]
    push word [bp+4]
    call draw_text
    pop  bx
    pop  ax
    pop  bp
    ret  6

; ---------- the world: the picture of the level, used by PLAYING, DYING and WIN ----------
; Draw the world picture, used by PLAYING, DYING, WIN (and PAUSED). Order = back to front:
; sky clear, map tiles, flag cloth, mushroom, enemies, Mario, HUD on top. (manual 5.13 step 9)
drw_world:
    call buf_clear
    call draw_map
    call flag_draw                  ; the cloth goes over the pole, under Mario
    call mush_draw
    call en_draw
    call draw_player
    call hud_draw
    ret

; Nothing to draw in the EXIT state.
drw_exit:
    ret

; The world as it was, plus a black box with PAUSED in yellow.
drw_pause:
    call drw_world
    push 112
    push 88
    push 96
    push 24
    push 0
    call fill_rect                  ; a black box ...
    push t_paused
    push 96
    push COL_YELLOW
    call draw_text_center           ; ... with PAUSED in it
    ret

; Title screen: the start of the level and Mario behind a black panel; menu lines are yellow when selected,
; white otherwise; ">" marks the selected line (x = 76 for START GAME, 92 for EXIT); help text below.
drw_title:
    call buf_clear
    call draw_map                   ; the start of the level behind the menu
    call draw_player
    push 24
    push 16
    push 272
    push 152
    push 0
    call fill_rect                  ; black panel
    push t_title
    push 28
    push COL_YELLOW
    call draw_text_center
    push t_world
    push 44
    push COL_WHITE
    call draw_text_center
    mov  ax, COL_WHITE              ; START GAME (yellow when selected)
    cmp  byte [menu_sel], 0
    jne  .start_colour
    mov  ax, COL_YELLOW
.start_colour:
    push t_start
    push 76
    push ax
    call draw_text_center
    mov  ax, COL_WHITE              ; EXIT
    cmp  byte [menu_sel], 1
    jne  .exit_colour
    mov  ax, COL_YELLOW
.exit_colour:
    push t_exit
    push 92
    push ax
    call draw_text_center
    mov  ax, 76                     ; the arrow goes left of the selected line
    cmp  byte [menu_sel], 0
    je   .marker
    mov  ax, 92
.marker:
    push t_marker
    push 104
    push ax
    push COL_YELLOW
    call draw_text
    push t_help1
    push 116
    push COL_WHITE
    call draw_text_center
    push t_help2
    push 128
    push COL_WHITE
    call draw_text_center
    push t_help3
    push 140
    push COL_WHITE
    call draw_text_center
    ret

; Black screen: LIFE LOST, WORLD 1-1, a small Mario and "X lives left".
drw_lifelost:
    call screen_black
    push t_lifelost
    push 48
    push COL_RED
    call draw_text_center
    push t_world
    push 72
    push COL_WHITE
    call draw_text_center
    push spr_mario_s                ; Mario, and how many lives he has left
    push 120
    push 96
    push 16
    push 0
    call draw_sprite
    push s_x
    push 144
    push 100
    push COL_WHITE
    call draw_text
    push word [lives]
    push 0
    push 2
    push 152
    push 100
    push COL_WHITE
    call draw_num32
    ret

; Black screen: GAME OVER, the final score, PRESS ENTER.
drw_gameover:
    call screen_black
    push t_gameover
    push 72
    push COL_RED
    call draw_text_center
    call draw_score_block
    push t_press
    push 144
    push COL_YELLOW
    call draw_text_center
    ret

; Black screen: LEVEL COMPLETE, the score, the coins, PRESS ENTER.
drw_complete:
    call screen_black
    push t_complete
    push 48
    push COL_YELLOW
    call draw_text_center
    call draw_score_block
    push s_coins
    push 124
    push COL_WHITE
    call draw_text_center
    push word [coins]
    push 0
    push 2
    push 152
    push 136
    push COL_WHITE
    call draw_num32
    push t_press
    push 160
    push COL_YELLOW
    call draw_text_center
    ret

; ---------- draw_score_block: "SCORE" and the 6-digit score in the middle of the screen ----------
; "SCORE" and the 6-digit score centred on the screen (used by GAME OVER and LEVEL COMPLETE).
; x = (320 - 6 * 8) / 2 = 136.
draw_score_block:
    push s_score
    push 92
    push COL_WHITE
    call draw_text_center
    push word [score_lo]
    push word [score_hi]
    push 6
    push 136                        ; (320 - 6 * 8) / 2
    push 104
    push COL_WHITE
    call draw_num32
    ret
