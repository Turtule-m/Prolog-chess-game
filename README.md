# Prolog Chess – intelligent agent + Python interface

| File | Role |
|---|---|
| `chess.pl` | **All the logic**: board, movement rules, check/checkmate/stalemate, draws, and the AI agent (negamax + alpha-beta). |
| `chess_gui.py` | **Interface only** (tkinter): draws the board, sends clicks and typed moves to Prolog, then displays Prolog's answer. |

## Requirements
- SWI-Prolog 8+ (https://www.swi-prolog.org). `swipl` must be on your PATH. If it isn't, set the `SWIPL` environment variable to the full path of the executable.
- Python 3.8+ with tkinter. It comes with the python.org installers. On Linux: `sudo apt install python3-tk`.
- No pip packages are needed. Python starts Prolog as a child process and the two exchange one text line per command.

## Run
```bash
python chess_gui.py          # graphical game
swipl chess.pl               # terminal game, then type:  play.
```

## Features
- Modes: Human vs Human, Human vs Computer (pick your colour, so you choose who moves first), Computer vs Computer
- Full rule enforcement: blocked paths, check, castling, en passant, promotion (with a choice of piece)
- Game end: checkmate, stalemate, insufficient material, threefold repetition
- Typed moves (`e2e4`) get an explanation when they are illegal ("a knight cannot move from b1 to b3", "that move would leave your king in check")
- Click-to-move with legal targets highlighted, plus last-move and check highlighting
- Undo, flip board, move list, agent search depth from 1 to 4
- Terminal mode keeps the original extras: instructions screen, `quit`, `0(^-^)0` when the game ends and `{^.^}o[~]` when you quit

## How the agent works (for the report)
1. **Perception**: the current position `st(Board, Side, Castling, EnPassant)`.
2. **Actions**: `legal_move/3` generates every legal move. It works as a pseudo-move filtered by "my king is not in check afterwards".
3. **Evaluation**: material (P=100, N=320, B=330, R=500, Q=900) plus positional bonuses (centralisation, pawn advancement, king safety).
4. **Decision**: negamax with alpha-beta pruning to depth *d*. Captures and promotions are searched first. Mate scores prefer the fastest mate.
5. **Action**: the chosen move builds a new position, and that position is pushed on the game stack.

Depth 2 is instant. Depth 3 takes a few seconds per move. Depth 4 can be slow, because Prolog copies the board on every move.
