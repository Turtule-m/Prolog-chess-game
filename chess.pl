/*  chess.pl  --  Chess rules + intelligent agent in SWI-Prolog
 *
 *  Two ways to use this file:
 *    1. Terminal game :  swipl chess.pl     then   ?- play.
 *    2. Engine for the Python GUI (chess_gui.py), started as
 *           swipl -q -g server -t halt chess.pl
 *       and driven line by line over stdin/stdout.
 *
 *  Board: a compound term b(S1,...,S64), square (X,Y) is argument (Y-1)*8+X,
 *  X = file 1..8 (a..h), Y = rank 1..8.  Each square holds a piece atom
 *  (wp,wn,wb,wr,wq,wk,bp,...) or e (empty).  Prolog terms are immutable, so a
 *  move never changes a board: it BUILDS a new one.  The "current game" is a
 *  stack of positions kept with assert/retract (the only mutable state).
 *
 *  Position: st(Board, SideToMove, CastlingRights, EnPassantSquare)
 *  Move:     mv(X1,Y1,X2,Y2,Promotion)      Promotion = none | q | r | b | n
 */

:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(pairs)).
:- use_module(library(random)).
:- use_module(library(readutil)).

:- dynamic game_stack/1.     % [CurrentPosition, Previous, ...]
:- dynamic move_log/1.       % [LastMoveAtom, ...]

/* ------------------------------------------------------------------ */
/*  1. Facts about pieces and the board                               */
/* ------------------------------------------------------------------ */

piece(wp,w,p). piece(wn,w,n). piece(wb,w,b). piece(wr,w,r). piece(wq,w,q). piece(wk,w,k).
piece(bp,b,p). piece(bn,b,n). piece(bb,b,b). piece(br,b,r). piece(bq,b,q). piece(bk,b,k).

opponent(w,b).  opponent(b,w).
color_name(w,'White').  color_name(b,'Black').

piece_name(p,pawn). piece_name(n,knight). piece_name(b,bishop).
piece_name(r,rook). piece_name(q,queen).  piece_name(k,king).

piece_char(wp,'P'). piece_char(wn,'N'). piece_char(wb,'B').
piece_char(wr,'R'). piece_char(wq,'Q'). piece_char(wk,'K').
piece_char(bp,p).   piece_char(bn,n).   piece_char(bb,b).
piece_char(br,r).   piece_char(bq,q).   piece_char(bk,k).
piece_char(e,'.').

on_board(X,Y) :- X >= 1, X =< 8, Y >= 1, Y =< 8.

square_index(X,Y,I) :- I is (Y-1)*8 + X.

at(B,X,Y,P) :- square_index(X,Y,I), arg(I,B,P).

%  set_squares(+Board, +[sq(X,Y,Piece)...], -NewBoard)
set_squares(B, Changes, B2) :-
    B =.. [b|L],
    foldl(apply_change, Changes, L, L2),
    B2 =.. [b|L2].

apply_change(sq(X,Y,P), L, L2) :-
    square_index(X,Y,I),
    replace_nth(I, L, P, L2).

replace_nth(1, [_|T], P, [P|T]) :- !.
replace_nth(N, [H|T], P, [H|T2]) :- N1 is N-1, replace_nth(N1, T, P, T2).

initial_state(st(B, w, [wk,wq,bk,bq], none)) :-
    R1 = [wr,wn,wb,wq,wk,wb,wn,wr],
    R2 = [wp,wp,wp,wp,wp,wp,wp,wp],
    E  = [e,e,e,e,e,e,e,e],
    R7 = [bp,bp,bp,bp,bp,bp,bp,bp],
    R8 = [br,bn,bb,bq,bk,bb,bn,br],
    append([R1,R2,E,E,E,E,R7,R8], L),
    B =.. [b|L].

/* ------------------------------------------------------------------ */
/*  2. Movement rules (each rule only describes what is TRUE)         */
/* ------------------------------------------------------------------ */

rook_dir(1,0).  rook_dir(-1,0).  rook_dir(0,1).  rook_dir(0,-1).
bishop_dir(1,1). bishop_dir(1,-1). bishop_dir(-1,1). bishop_dir(-1,-1).
queen_dir(DX,DY) :- rook_dir(DX,DY) ; bishop_dir(DX,DY).
king_step(DX,DY) :- queen_dir(DX,DY).

knight_jump(1,2).   knight_jump(2,1).   knight_jump(2,-1).  knight_jump(1,-2).
knight_jump(-1,-2). knight_jump(-2,-1). knight_jump(-2,1).  knight_jump(-1,2).

pawn_dir(w,1).    pawn_dir(b,-1).
pawn_start(w,2).  pawn_start(b,7).
promo_rank(w,8).  promo_rank(b,1).

%  Target square is on the board and empty or holds an enemy piece.
free_or_enemy(B,C,X,Y) :-
    on_board(X,Y),
    at(B,X,Y,P),
    (   P == e -> true
    ;   piece(P,C2,_), C2 \== C
    ).

%  pseudo_move(+State, -Move): follows piece rules, may still leave king in check
pseudo_move(st(B,C,Cas,EP), mv(X1,Y1,X2,Y2,Pr)) :-
    between(1,8,Y1), between(1,8,X1),
    at(B,X1,Y1,P), P \== e,
    piece(P,C,T),
    piece_target(T, B, C, Cas, EP, X1, Y1, X2, Y2, Pr).

piece_target(n,B,C,_,_,X1,Y1,X2,Y2,none) :-
    knight_jump(DX,DY), X2 is X1+DX, Y2 is Y1+DY, free_or_enemy(B,C,X2,Y2).
piece_target(k,B,C,_,_,X1,Y1,X2,Y2,none) :-
    king_step(DX,DY), X2 is X1+DX, Y2 is Y1+DY, free_or_enemy(B,C,X2,Y2).
piece_target(k,B,C,Cas,_,X1,Y1,X2,Y1,none) :-
    castle(B,C,Cas,X1,Y1,X2).
piece_target(r,B,C,_,_,X1,Y1,X2,Y2,none) :-
    rook_dir(DX,DY), slide(B,C,X1,Y1,DX,DY,X2,Y2).
piece_target(b,B,C,_,_,X1,Y1,X2,Y2,none) :-
    bishop_dir(DX,DY), slide(B,C,X1,Y1,DX,DY,X2,Y2).
piece_target(q,B,C,_,_,X1,Y1,X2,Y2,none) :-
    queen_dir(DX,DY), slide(B,C,X1,Y1,DX,DY,X2,Y2).
piece_target(p,B,C,_,EP,X1,Y1,X2,Y2,Pr) :-
    pawn_target(B,C,EP,X1,Y1,X2,Y2),
    promotion(C,Y2,Pr).

%  Sliding pieces: keep going while squares are empty, stop on the first
%  piece (capture it if it is an enemy). Recursion replaces a loop.
slide(B,C,X,Y,DX,DY,X2,Y2) :-
    X1 is X+DX, Y1 is Y+DY,
    on_board(X1,Y1),
    at(B,X1,Y1,P),
    (   P == e
    ->  ( X2 = X1, Y2 = Y1
        ; slide(B,C,X1,Y1,DX,DY,X2,Y2) )
    ;   piece(P,C2,_), C2 \== C, X2 = X1, Y2 = Y1
    ).

pawn_target(B,C,_,X,Y,X,Y2) :-                     % one square forward
    pawn_dir(C,D), Y2 is Y+D, on_board(X,Y2), at(B,X,Y2,e).
pawn_target(B,C,_,X,Y,X,Y3) :-                     % two squares on first move
    pawn_start(C,Y), pawn_dir(C,D),
    Y2 is Y+D, at(B,X,Y2,e),
    Y3 is Y+2*D, at(B,X,Y3,e).
pawn_target(B,C,_,X,Y,X2,Y2) :-                    % diagonal capture
    pawn_dir(C,D), member(DX,[-1,1]),
    X2 is X+DX, Y2 is Y+D, on_board(X2,Y2),
    at(B,X2,Y2,P), P \== e, piece(P,C2,_), C2 \== C.
pawn_target(_,C,sq(EX,EY),X,Y,EX,EY) :-            % en passant
    pawn_dir(C,D), EY =:= Y+D, abs(EX-X) =:= 1.

promotion(C,Y,Pr) :-
    (   promo_rank(C,Y) -> member(Pr,[q,r,b,n]) ; Pr = none ).

%  Castling: rights still held, path empty, king not passing through check.
castle(B,w,Cas,5,1,7) :-
    memberchk(wk,Cas), at(B,8,1,wr), at(B,6,1,e), at(B,7,1,e),
    \+ attacked(B,5,1,b), \+ attacked(B,6,1,b), \+ attacked(B,7,1,b).
castle(B,w,Cas,5,1,3) :-
    memberchk(wq,Cas), at(B,1,1,wr), at(B,2,1,e), at(B,3,1,e), at(B,4,1,e),
    \+ attacked(B,5,1,b), \+ attacked(B,4,1,b), \+ attacked(B,3,1,b).
castle(B,b,Cas,5,8,7) :-
    memberchk(bk,Cas), at(B,8,8,br), at(B,6,8,e), at(B,7,8,e),
    \+ attacked(B,5,8,w), \+ attacked(B,6,8,w), \+ attacked(B,7,8,w).
castle(B,b,Cas,5,8,3) :-
    memberchk(bq,Cas), at(B,1,8,br), at(B,2,8,e), at(B,3,8,e), at(B,4,8,e),
    \+ attacked(B,5,8,w), \+ attacked(B,4,8,w), \+ attacked(B,3,8,w).

/* ------------------------------------------------------------------ */
/*  3. Attack / check                                                 */
/* ------------------------------------------------------------------ */

%  attacked(+Board, +X, +Y, +ByColor)
attacked(B,X,Y,By) :-
    (   pawn_dir(By,D), PY is Y-D, member(DX,[-1,1]), PX is X+DX,
        on_board(PX,PY), at(B,PX,PY,P), piece(P,By,p)
    ;   knight_jump(DX,DY), NX is X+DX, NY is Y+DY,
        on_board(NX,NY), at(B,NX,NY,P), piece(P,By,n)
    ;   king_step(DX,DY), KX is X+DX, KY is Y+DY,
        on_board(KX,KY), at(B,KX,KY,P), piece(P,By,k)
    ;   rook_dir(DX,DY), first_piece(B,X,Y,DX,DY,P),
        piece(P,By,T), ( T == r ; T == q )
    ;   bishop_dir(DX,DY), first_piece(B,X,Y,DX,DY,P),
        piece(P,By,T), ( T == b ; T == q )
    ), !.

first_piece(B,X,Y,DX,DY,P) :-
    X1 is X+DX, Y1 is Y+DY,
    on_board(X1,Y1),
    at(B,X1,Y1,P0),
    (   P0 == e -> first_piece(B,X1,Y1,DX,DY,P) ; P = P0 ).

king_square(B,C,X,Y) :-
    piece(K,C,k),
    between(1,64,I), arg(I,B,K), !,
    X is (I-1) mod 8 + 1,
    Y is (I-1) // 8 + 1.

in_check(B,C) :-
    king_square(B,C,X,Y),
    opponent(C,O),
    attacked(B,X,Y,O).

/* ------------------------------------------------------------------ */
/*  4. Making a move = building the next state                        */
/* ------------------------------------------------------------------ */

make_move(st(B,C,Cas,_), mv(X1,Y1,X2,Y2,Pr), st(B2,O,Cas2,EP2)) :-
    at(B,X1,Y1,P), piece(P,C,T),
    (   Pr == none -> NewP = P ; piece(NewP,C,Pr) ),
    extra_changes(T,B,C,X1,Y1,X2,Y2,Extra),
    set_squares(B, [sq(X1,Y1,e), sq(X2,Y2,NewP) | Extra], B2),
    opponent(C,O),
    (   T == p, abs(Y2-Y1) =:= 2
    ->  MY is (Y1+Y2) // 2, EP2 = sq(X1,MY)
    ;   EP2 = none
    ),
    update_castling(Cas, X1,Y1,X2,Y2, Cas2).

extra_changes(p,B,_,X1,Y1,X2,Y2,[sq(X2,Y1,e)]) :-      % en passant capture
    X1 =\= X2, at(B,X2,Y2,e), !.
extra_changes(k,_,C,5,Y,7,Y,[sq(8,Y,e), sq(6,Y,R)]) :- !, piece(R,C,r).
extra_changes(k,_,C,5,Y,3,Y,[sq(1,Y,e), sq(4,Y,R)]) :- !, piece(R,C,r).
extra_changes(_,_,_,_,_,_,_,[]).

%  A castling right is lost as soon as its king or rook square is touched.
update_castling(Cas, X1,Y1,X2,Y2, Cas2) :-
    exclude(right_lost([X1-Y1, X2-Y2]), Cas, Cas2).

right_lost(Squares, Right) :-
    right_square(Right, Sq), memberchk(Sq, Squares), !.

right_square(wk,5-1). right_square(wk,8-1).
right_square(wq,5-1). right_square(wq,1-1).
right_square(bk,5-8). right_square(bk,8-8).
right_square(bq,5-8). right_square(bq,1-8).

%  A legal move is a pseudo move that does not leave our own king in check.
legal_move(S, M, S2) :-
    pseudo_move(S, M),
    make_move(S, M, S2),
    S  = st(_,C,_,_),
    S2 = st(B2,_,_,_),
    \+ in_check(B2, C).

/* ------------------------------------------------------------------ */
/*  5. Game status                                                    */
/* ------------------------------------------------------------------ */

position_status(S, Stack, Status) :-
    S = st(B,C,_,_),
    (   \+ legal_move(S,_,_)
    ->  ( in_check(B,C) -> Status = checkmate ; Status = stalemate )
    ;   insufficient_material(B)
    ->  Status = draw_material
    ;   repetition_count(S, Stack, N), N >= 3
    ->  Status = draw_repetition
    ;   in_check(B,C)
    ->  Status = check
    ;   Status = playing
    ).

game_over(checkmate).
game_over(stalemate).
game_over(draw_material).
game_over(draw_repetition).

repetition_count(S, Stack, N) :-
    include(==(S), Stack, Same),
    length(Same, N).

insufficient_material(B) :-
    B =.. [_|L],
    exclude(king_or_empty, L, Rest),
    (   Rest == []
    ;   Rest = [P], piece(P,_,T), ( T == n ; T == b )
    ), !.

king_or_empty(e). king_or_empty(wk). king_or_empty(bk).

/* ------------------------------------------------------------------ */
/*  6. The intelligent agent: evaluation + negamax with alpha-beta    */
/* ------------------------------------------------------------------ */

value(p,100). value(n,320). value(b,330). value(r,500). value(q,900). value(k,0).

%  Score from the point of view of the side to move.
evaluate(st(B,C,_,_), Score) :-
    B =.. [_|L],
    eval_squares(L, 1, 0, White),
    (   C == w -> Score = White ; Score is -White ).

eval_squares([], _, Acc, Acc).
eval_squares([P|Ps], I, Acc, Score) :-
    (   P == e
    ->  Acc1 = Acc
    ;   piece(P,C,T),
        X is (I-1) mod 8 + 1,
        Y is (I-1) // 8 + 1,
        value(T,V),
        positional(T,C,X,Y,Bonus),
        V1 is V + Bonus,
        (   C == w -> Acc1 is Acc + V1 ; Acc1 is Acc - V1 )
    ),
    I1 is I + 1,
    eval_squares(Ps, I1, Acc1, Score).

centrality(X,Y,Cn) :- Cn is 14 - abs(2*X-9) - abs(2*Y-9).   % 0 corner .. 12 centre

positional(p,C,X,Y,B) :-
    ( C == w -> Adv is Y-2 ; Adv is 7-Y ),
    centrality(X,Y,Cn), B is Adv*8 + Cn.
positional(n,_,X,Y,B) :- centrality(X,Y,Cn), B is Cn*4 - 20.
positional(b,_,X,Y,B) :- centrality(X,Y,Cn), B is Cn*2.
positional(r,C,_,Y,B) :-
    (   ( C == w, Y =:= 7 ; C == b, Y =:= 2 ) -> B = 20 ; B = 0 ).
positional(q,_,X,Y,B) :- centrality(X,Y,Cn), B is Cn.
positional(k,C,X,Y,B) :-
    centrality(X,Y,Cn),
    ( C == w -> Home is Y-1 ; Home is 8-Y ),
    B is -Cn*2 - Home*10.

mate_score(100000).

%  Captures and promotions are searched first: better alpha-beta pruning.
move_key(st(B,_,_,_), mv(X1,Y1,X2,Y2,Pr), K) :-
    at(B,X1,Y1,P), piece(P,_,T), value(T,AV),
    at(B,X2,Y2,Q),
    (   Pr \== none -> K = -9000
    ;   Q \== e     -> piece(Q,_,VT), value(VT,VV), K is AV//100 - VV*10
    ;   K = 0
    ).

ordered_children(S, Shuffle, Children) :-
    findall(K-(M-S2), ( legal_move(S,M,S2), move_key(S,M,K) ), Keyed),
    (   Shuffle == true -> random_permutation(Keyed, K1) ; K1 = Keyed ),
    keysort(K1, Sorted),
    pairs_values(Sorted, Children).

negamax(S, Depth, Alpha, Beta, Score) :-
    (   Depth =< 0
    ->  evaluate(S, Score)
    ;   ordered_children(S, false, Children),
        (   Children == []
        ->  S = st(B,C,_,_),
            (   in_check(B,C)
            ->  mate_score(M), Score is -(M + Depth)   % mated: very bad
            ;   Score = 0                              % stalemate
            )
        ;   D1 is Depth - 1,
            ab_loop(Children, D1, Alpha, Beta, -1000000, Score)
        )
    ).

ab_loop([], _, _, _, Best, Best).
ab_loop([_-S2|Rest], D, Alpha, Beta, Best0, Best) :-
    NA is -Beta, NB is -Alpha,
    negamax(S2, D, NA, NB, V0),
    V is -V0,
    Best1  is max(Best0, V),
    Alpha1 is max(Alpha, V),
    (   Alpha1 >= Beta
    ->  Best = Best1                                    % cut-off
    ;   ab_loop(Rest, D, Alpha1, Beta, Best1, Best)
    ).

%  best_move(+State, +Depth, -Move, -Score)
best_move(S, Depth, BestMove, BestScore) :-
    ordered_children(S, true, Children),
    Children \== [],
    D1 is max(0, Depth - 1),
    root_loop(Children, D1, -1000000, 1000000, none, -1000000, BestMove, BestScore).

root_loop([], _, _, _, M, S, M, S).
root_loop([M-S2|Rest], D, Alpha, Beta, M0, S0, BM, BS) :-
    NA is -Beta, NB is -Alpha,
    negamax(S2, D, NA, NB, V0),
    V is -V0,
    (   V > S0 -> M1 = M, S1 = V ; M1 = M0, S1 = S0 ),
    Alpha1 is max(Alpha, V),
    root_loop(Rest, D, Alpha1, Beta, M1, S1, BM, BS).

/* ------------------------------------------------------------------ */
/*  7. Notation: "e2e4", "e7e8q"                                      */
/* ------------------------------------------------------------------ */

square_codes(X,Y,[FC,RC]) :- FC is 0'a + X - 1, RC is 0'0 + Y.

move_atom(mv(X1,Y1,X2,Y2,Pr), A) :-
    square_codes(X1,Y1,C1), square_codes(X2,Y2,C2),
    (   Pr == none -> PC = [] ; atom_codes(Pr, PC) ),
    append([C1,C2,PC], Codes),
    atom_codes(A, Codes).

square_text(X,Y,A) :- square_codes(X,Y,Cs), atom_codes(A,Cs).

parse_move(Text, mv(X1,Y1,X2,Y2,Pr)) :-
    string_lower(Text, Low),
    string_codes(Low, Cs),
    Cs = [F1,R1,F2,R2|Rest],
    X1 is F1 - 0'a + 1, Y1 is R1 - 0'0,
    X2 is F2 - 0'a + 1, Y2 is R2 - 0'0,
    on_board(X1,Y1), on_board(X2,Y2),
    (   Rest == [] -> Pr = none
    ;   Rest = [PC], memberchk(PC, [0'q,0'r,0'b,0'n]), atom_codes(Pr, [PC])
    ).

%  Match the typed move against the legal ones (promotion defaults to queen).
find_legal(S, mv(X1,Y1,X2,Y2,Pr0), M, S2) :-
    (   Pr0 == none -> member(Pr, [none,q]) ; Pr = Pr0 ),
    M = mv(X1,Y1,X2,Y2,Pr),
    legal_move(S, M, S2), !.

%  Tell the player WHICH rule the move breaks.
explain_illegal(st(B,C,Cas,EP), mv(X1,Y1,X2,Y2,Pr), Msg) :-
    square_text(X1,Y1,From), square_text(X2,Y2,To),
    at(B,X1,Y1,P),
    (   P == e
    ->  format(atom(Msg), 'There is no piece on ~w.', [From])
    ;   piece(P,PC,T), PC \== C
    ->  color_name(C,N), format(atom(Msg), 'That is not your piece - it is ~w''s turn.', [N])
    ;   ( Pr == none -> member(Pr1,[none,q]) ; Pr1 = Pr ),
        pseudo_move(st(B,C,Cas,EP), mv(X1,Y1,X2,Y2,Pr1))
    ->  format(atom(Msg), 'Illegal: that move would leave your king in check.', [])
    ;   piece(P,_,T), piece_name(T,Name)
    ->  format(atom(Msg), 'Illegal: a ~w cannot move from ~w to ~w.', [Name,From,To])
    ;   Msg = 'Illegal move.'
    ).

/* ------------------------------------------------------------------ */
/*  8. Game state management (the only mutable part)                  */
/* ------------------------------------------------------------------ */

reset_game :-
    retractall(game_stack(_)), retractall(move_log(_)),
    initial_state(S),
    assertz(game_stack([S])), assertz(move_log([])).

current(S) :- game_stack([S|_]).

push_state(S, MoveAtom) :-
    retract(game_stack(St)),  assertz(game_stack([S|St])),
    retract(move_log(L)),     assertz(move_log([MoveAtom|L])).

undo_move :-
    (   game_stack([_,Prev|Rest])
    ->  retract(game_stack(_)), assertz(game_stack([Prev|Rest])),
        retract(move_log([_|L])), assertz(move_log(L))
    ;   true
    ).

current_status(Status) :-
    current(S), game_stack(Stack),
    position_status(S, Stack, Status).

/* ------------------------------------------------------------------ */
/*  9. Server mode for the Python GUI (one line in, one line out)     */
/*     Commands: new | state | move e2e4 | ai <depth> | undo | quit   */
/* ------------------------------------------------------------------ */

server :-
    reset_game,
    reply('Ready'),
    server_loop.

server_loop :-
    read_line_to_string(user_input, Line),
    (   Line == end_of_file
    ->  halt
    ;   split_string(Line, " ", " \t\r\n", Parts0),
        exclude(==(""), Parts0, Parts),
        (   catch(handle(Parts), _Err, reply('Internal error in Prolog'))
        ->  true
        ;   reply('Command failed')
        ),
        server_loop
    ).

handle(["quit"]) :- !, halt.
handle(["new"])  :- !, reset_game, reply('New game started').
handle(["state"]) :- !, reply('').
handle(["undo"]) :- !, undo_move, reply('Move undone').
handle(["move", Text]) :- !,
    current_status(Status),
    (   game_over(Status)
    ->  reply('The game is over.')
    ;   \+ parse_move(Text, _)
    ->  reply('Bad format - type moves like e2e4')
    ;   parse_move(Text, P), current(S),
        (   find_legal(S, P, M, S2)
        ->  move_atom(M, A), push_state(S2, A), reply('')
        ;   explain_illegal(S, P, Msg), reply(Msg)
        )
    ).
handle(["ai", DText]) :- !,
    number_string(D, DText),
    current_status(Status),
    (   game_over(Status)
    ->  reply('The game is over.')
    ;   current(S),
        best_move(S, D, M, Score),
        make_move(S, M, S2),
        move_atom(M, A),
        push_state(S2, A),
        format(atom(Msg), 'Computer played ~w (evaluation ~w)', [A, Score]),
        reply(Msg)
    ).
handle(_) :- reply('Unknown command').

reply(Msg) :-
    current(S), S = st(B,C,_,_),
    current_status(Status),
    B =.. [_|L], maplist(piece_char, L, Chars), atom_chars(BoardA, Chars),
    (   game_over(Status)
    ->  MoveAtoms = []
    ;   findall(A, ( legal_move(S,M,_), move_atom(M,A) ), MoveAtoms)
    ),
    atomic_list_concat(MoveAtoms, ',', MovesA),
    move_log(Log), reverse(Log, Chron),
    atomic_list_concat(Chron, ' ', HistA),
    (   Log = [Last|_] -> true ; Last = '' ),
    format("STATE;board=~w;turn=~w;status=~w;last=~w;moves=~w;history=~w;msg=~w~n",
           [BoardA, C, Status, Last, MovesA, HistA, Msg]),
    flush_output.

/* ------------------------------------------------------------------ */
/*  10. Terminal mode:  ?- play.                                      */
/* ------------------------------------------------------------------ */

play :-
    print_instructions,
    reset_game,
    choose_mode(Mode),
    text_loop(Mode).

choose_mode(Mode) :-
    writeln('Choose a mode:  1 = Human vs Human   2 = Human vs Computer'),
    prompt_line('Mode > ', L),
    (   L == "2"
    ->  prompt_line('Play as white or black? (w/b) > ', CL),
        ( CL == "b" -> Human = b ; Human = w ),
        opponent(Human, Ai),
        Mode = vs_ai(Ai, 2)
    ;   Mode = two_players
    ).

prompt_line(Prompt, Line) :-
    format("~w", [Prompt]), flush_output,
    read_line_to_string(user_input, L0),
    (   L0 == end_of_file -> Line = "quit"
    ;   normalize_space(string(L1), L0), string_lower(L1, Line)
    ).

text_loop(Mode) :-
    current(S), S = st(_,C,_,_),
    current_status(Status),
    nl, print_board(S),
    (   game_over(Status)
    ->  announce(Status, C)
    ;   ( Status == check -> writeln('Check!') ; true ),
        (   Mode = vs_ai(C, Depth)
        ->  writeln('Computer is thinking...'),
            best_move(S, Depth, M, _), make_move(S, M, S2),
            move_atom(M, A), push_state(S2, A),
            format("Computer plays ~w~n", [A]),
            text_loop(Mode)
        ;   color_name(C, Name),
            format(atom(P), '~w to move (e.g. e2e4, help, undo, quit) > ', [Name]),
            prompt_line(P, Line),
            text_command(Line, Mode)
        )
    ).

text_command("quit", _) :- !,
    writeln('{^.^}o[~]   Game quit. Thanks for playing!').
text_command("help", Mode) :- !, print_instructions, text_loop(Mode).
text_command("", Mode) :- !, text_loop(Mode).
text_command("undo", Mode) :- !,
    undo_move,
    ( Mode = vs_ai(_,_) -> undo_move ; true ),
    text_loop(Mode).
text_command(Line, Mode) :-
    current(S),
    (   \+ parse_move(Line, _)
    ->  writeln('Please type a move like e2e4 (or help / undo / quit).')
    ;   parse_move(Line, P),
        (   find_legal(S, P, M, S2)
        ->  move_atom(M, A), push_state(S2, A)
        ;   explain_illegal(S, P, Msg), writeln(Msg)
        )
    ),
    text_loop(Mode).

announce(checkmate, Loser) :-
    opponent(Loser, Winner), color_name(Winner, W),
    format("Checkmate! ~w wins!   0(^-^)0~n", [W]).
announce(stalemate, _)       :- writeln('Stalemate - it is a draw.   0(^-^)0').
announce(draw_material, _)   :- writeln('Draw - not enough material to checkmate.   0(^-^)0').
announce(draw_repetition, _) :- writeln('Draw by threefold repetition.   0(^-^)0').

print_board(st(B,_,_,_)) :-
    writeln('    a b c d e f g h'),
    writeln('  +-----------------+'),
    forall(between(0,7,K),
           (   Y is 8-K,
               format("~w | ", [Y]),
               forall(between(1,8,X),
                      ( at(B,X,Y,P), piece_char(P,Ch), format("~w ", [Ch]) )),
               format("| ~w~n", [Y])
           )),
    writeln('  +-----------------+'),
    writeln('    a b c d e f g h'),
    writeln('  UPPERCASE = White, lowercase = Black').

print_instructions :-
    nl,
    writeln('=================== PROLOG CHESS ==================='),
    writeln('Type a move as <from><to>, e.g. e2e4 (pawn a2 -> a4 is a2a4).'),
    writeln('Files a-h are the X coordinate, ranks 1-8 the Y coordinate.'),
    writeln('Promotion: add the piece letter, e.g. e7e8q (default queen).'),
    writeln('King   : one square in any direction (castling: e1g1 / e1c1)'),
    writeln('Queen  : any distance up, down, left, right or diagonally'),
    writeln('Rook   : any distance up, down, left or right'),
    writeln('Bishop : any distance diagonally'),
    writeln('Knight : L-shape (2+1), the only piece that jumps'),
    writeln('Pawn   : 1 forward (2 on its first move), captures diagonally,'),
    writeln('         never backwards; en passant supported'),
    writeln('Pieces cannot pass through others; no move may leave your king in check.'),
    writeln('Commands: help, undo, quit'),
    writeln('====================================================').

:- initialization(format(user_error, "Prolog chess loaded. Type  play.  to start a terminal game.~n", [])).
