#!/usr/bin/env python3
"""
chess_gui.py  --  Tkinter interface for the Prolog chess engine (chess.pl).

Python only draws the board and collects clicks / typed moves.
Every rule, every legality check, the game status and the computer's
decisions come from Prolog, which runs as a child process:

        swipl -q -g server -t halt chess.pl

Protocol (one line each way):
    -> new | state | move e2e4 | ai 3 | undo | quit
    <- STATE;board=<64 chars a1..h8>;turn=w;status=playing;last=e2e4;
             moves=e7e5,...;history=e2e4 e7e5;msg=...
"""
import os
import queue
import shutil
import subprocess
import sys
import threading
import tkinter as tk
from tkinter import messagebox, ttk

HERE = os.path.dirname(os.path.abspath(__file__))
PL_FILE = os.path.join(HERE, "chess.pl")

SQ = 72                      # square size in pixels
LIGHT, DARK = "#EEEED2", "#769656"
SEL_LIGHT, SEL_DARK = "#F6F669", "#BACA2B"
LAST_LIGHT, LAST_DARK = "#F5F682", "#B9CA43"
CHECK_COLOR = "#E05A5A"
DOT_COLOR = "#2F4F2F"

# (filled glyph, outline glyph) – white pieces = filled white + black outline
GLYPHS = {"k": ("\u265A", "\u2654"), "q": ("\u265B", "\u2655"), "r": ("\u265C", "\u2656"),
          "b": ("\u265D", "\u2657"), "n": ("\u265E", "\u2658"), "p": ("\u265F", "\u2659")}

GAME_OVER = {"checkmate", "stalemate", "draw_material", "draw_repetition"}
NAMES = {"w": "White", "b": "Black"}


# --------------------------------------------------------------------------
#  Prolog bridge
# --------------------------------------------------------------------------
def find_swipl():
    env = os.environ.get("SWIPL")
    if env and os.path.exists(env):
        return env
    found = shutil.which("swipl")
    if found:
        return found
    for cand in (r"C:\Program Files\swipl\bin\swipl.exe",
                 r"C:\Program Files (x86)\swipl\bin\swipl.exe",
                 "/Applications/SWI-Prolog.app/Contents/MacOS/swipl",
                 "/opt/homebrew/bin/swipl", "/usr/local/bin/swipl", "/usr/bin/swipl"):
        if os.path.exists(cand):
            return cand
    return None


def parse_state(line):
    fields = dict(part.split("=", 1) for part in line.strip().split(";")[1:])
    fields["moves"] = fields["moves"].split(",") if fields.get("moves") else []
    fields["history"] = fields["history"].split() if fields.get("history") else []
    return fields


class PrologEngine:
    def __init__(self):
        exe = find_swipl()
        if exe is None:
            raise RuntimeError("SWI-Prolog (swipl) was not found.\n"
                               "Install it from https://www.swi-prolog.org and make sure "
                               "'swipl' is on your PATH (or set the SWIPL environment variable).")
        flags = subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0
        self.proc = subprocess.Popen(
            [exe, "-q", "-g", "server", "-t", "halt", PL_FILE],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            text=True, bufsize=1, encoding="utf-8", creationflags=flags)
        self.lock = threading.Lock()
        self.first_state = self._read_state()

    def _read_state(self):
        while True:
            line = self.proc.stdout.readline()
            if not line:
                raise RuntimeError("The Prolog engine stopped.\n"
                                   "Run  swipl chess.pl  in a terminal to see the error.")
            if line.startswith("STATE;"):
                return parse_state(line)

    def send(self, command):
        with self.lock:
            self.proc.stdin.write(command + "\n")
            self.proc.stdin.flush()
            return self._read_state()

    def close(self):
        try:
            self.proc.stdin.write("quit\n")
            self.proc.stdin.flush()
            self.proc.wait(timeout=1)
        except Exception:
            self.proc.kill()


# --------------------------------------------------------------------------
#  GUI
# --------------------------------------------------------------------------
class ChessApp:
    def __init__(self, root, engine):
        self.root, self.engine = root, engine
        self.state = engine.first_state
        self.selected = None
        self.flipped = False
        self.busy = False            # True while the Prolog agent is thinking
        self.announced = False
        self.results = queue.Queue()

        root.title("Prolog Chess – intelligent agent")
        root.resizable(False, False)
        if sys.platform.startswith("win"):
            self.piece_font = ("Segoe UI Symbol", 42)
        elif sys.platform == "darwin":
            self.piece_font = ("Apple Symbols", 54)
        else:
            self.piece_font = ("DejaVu Sans", 42)

        self.canvas = tk.Canvas(root, width=8 * SQ, height=8 * SQ, highlightthickness=0)
        self.canvas.grid(row=0, column=0, padx=10, pady=10)
        self.canvas.bind("<Button-1>", self.on_click)

        side = ttk.Frame(root, padding=(0, 10, 10, 10))
        side.grid(row=0, column=1, sticky="ns")

        ttk.Label(side, text="Mode", font=("", 11, "bold")).pack(anchor="w")
        self.mode = tk.StringVar(value="hvc")
        for text, val in (("Human vs Human", "hvh"), ("Human vs Computer", "hvc"),
                          ("Computer vs Computer", "cvc")):
            ttk.Radiobutton(side, text=text, value=val, variable=self.mode,
                            command=self.after_state_change).pack(anchor="w")

        ttk.Label(side, text="You play (vs Computer)", font=("", 11, "bold")).pack(anchor="w", pady=(10, 0))
        self.human_color = tk.StringVar(value="w")
        row = ttk.Frame(side); row.pack(anchor="w")
        ttk.Radiobutton(row, text="White (move first)", value="w", variable=self.human_color,
                        command=self.after_state_change).pack(side="left")
        ttk.Radiobutton(row, text="Black", value="b", variable=self.human_color,
                        command=self.after_state_change).pack(side="left")

        row = ttk.Frame(side); row.pack(anchor="w", pady=(10, 0))
        ttk.Label(row, text="Agent depth (plies):").pack(side="left")
        self.depth = tk.IntVar(value=2)
        ttk.Spinbox(row, from_=1, to=4, width=4, textvariable=self.depth, state="readonly").pack(side="left", padx=4)

        row = ttk.Frame(side); row.pack(anchor="w", pady=10)
        ttk.Button(row, text="New game", command=self.new_game).pack(side="left")
        ttk.Button(row, text="Undo", command=self.undo).pack(side="left", padx=4)
        ttk.Button(row, text="Flip", command=self.flip).pack(side="left")

        ttk.Label(side, text="Type a move (e.g. e2e4):").pack(anchor="w")
        self.entry = ttk.Entry(side, width=18)
        self.entry.pack(anchor="w")
        self.entry.bind("<Return>", self.on_typed_move)

        self.status = ttk.Label(side, text="", font=("", 12, "bold"), wraplength=240)
        self.status.pack(anchor="w", pady=(12, 2))
        self.message = ttk.Label(side, text="", foreground="#8B0000", wraplength=240)
        self.message.pack(anchor="w")

        ttk.Label(side, text="Moves", font=("", 11, "bold")).pack(anchor="w", pady=(10, 0))
        self.history = tk.Listbox(side, width=26, height=12, font=("Courier", 11))
        self.history.pack(anchor="w", fill="y")

        root.protocol("WM_DELETE_WINDOW", self.quit)
        self.root.after(50, self.poll_results)
        self.after_state_change()

    # ---------------- helpers ----------------
    def piece_at(self, x, y):
        ch = self.state["board"][(y - 1) * 8 + (x - 1)]
        return None if ch == "." else ch

    def view_to_board(self, col, row):
        return (8 - col, row + 1) if self.flipped else (col + 1, 8 - row)

    @staticmethod
    def name(x, y):
        return "abcdefgh"[x - 1] + str(y)

    def is_ai(self, color):
        mode = self.mode.get()
        return mode == "cvc" or (mode == "hvc" and color != self.human_color.get())

    def game_over(self):
        return self.state["status"] in GAME_OVER

    # ---------------- drawing ----------------
    def redraw(self):
        cv, st = self.canvas, self.state
        cv.delete("all")
        last = st["last"]
        last_sqs = {last[:2], last[2:4]} if last else set()
        targets = {m[2:4] for m in st["moves"] if self.selected and m[:2] == self.selected}
        check_sq = None
        if st["status"] in ("check", "checkmate"):
            king = "K" if st["turn"] == "w" else "k"
            i = st["board"].index(king)
            check_sq = self.name(i % 8 + 1, i // 8 + 1)

        for row in range(8):
            for col in range(8):
                x, y = self.view_to_board(col, row)
                sq = self.name(x, y)
                light = (x + y) % 2 == 1
                fill = LIGHT if light else DARK
                if sq in last_sqs:
                    fill = LAST_LIGHT if light else LAST_DARK
                if sq == self.selected:
                    fill = SEL_LIGHT if light else SEL_DARK
                x0, y0 = col * SQ, row * SQ
                cv.create_rectangle(x0, y0, x0 + SQ, y0 + SQ, fill=fill, outline="")
                if sq == check_sq:
                    cv.create_oval(x0 + 4, y0 + 4, x0 + SQ - 4, y0 + SQ - 4, fill=CHECK_COLOR, outline="")
                p = self.piece_at(x, y)
                if p:
                    filled, outline = GLYPHS[p.lower()]
                    cx, cy = x0 + SQ / 2, y0 + SQ / 2 + 2
                    if p.isupper():
                        cv.create_text(cx, cy, text=filled, fill="white", font=self.piece_font)
                        cv.create_text(cx, cy, text=outline, fill="black", font=self.piece_font)
                    else:
                        cv.create_text(cx, cy, text=filled, fill="black", font=self.piece_font)
                if sq in targets:
                    if p:
                        cv.create_oval(x0 + 3, y0 + 3, x0 + SQ - 3, y0 + SQ - 3, outline=DOT_COLOR, width=4)
                    else:
                        r = SQ // 7
                        cv.create_oval(x0 + SQ / 2 - r, y0 + SQ / 2 - r, x0 + SQ / 2 + r, y0 + SQ / 2 + r,
                                       fill=DOT_COLOR, outline="")
                txt = DARK if light else LIGHT
                if col == 0:
                    cv.create_text(x0 + 3, y0 + 3, text=str(y), anchor="nw", fill=txt, font=("", 9, "bold"))
                if row == 7:
                    cv.create_text(x0 + SQ - 3, y0 + SQ - 2, text="abcdefgh"[x - 1], anchor="se",
                                   fill=txt, font=("", 9, "bold"))

    def refresh_panel(self):
        st = self.state
        turn = NAMES[st["turn"]]
        other = NAMES["b" if st["turn"] == "w" else "w"]
        status = {
            "playing": f"{turn} to move",
            "check": f"Check! {turn} to move",
            "checkmate": f"Checkmate – {other} wins!  0(^-^)0",
            "stalemate": "Stalemate – draw  0(^-^)0",
            "draw_material": "Draw – insufficient material  0(^-^)0",
            "draw_repetition": "Draw by threefold repetition  0(^-^)0",
        }.get(st["status"], st["status"])
        if self.busy:
            status = "Computer is thinking…"
        self.status.config(text=status)
        self.message.config(text=st.get("msg", ""))
        self.history.delete(0, tk.END)
        h = st["history"]
        for i in range(0, len(h), 2):
            black = h[i + 1] if i + 1 < len(h) else ""
            self.history.insert(tk.END, f"{i // 2 + 1:>3}. {h[i]:<7}{black}")
        self.history.see(tk.END)

    # ---------------- state flow ----------------
    def apply(self, new_state):
        self.state = new_state
        self.selected = None
        self.after_state_change()

    def after_state_change(self):
        self.redraw()
        self.refresh_panel()
        if self.game_over():
            if not self.announced:
                self.announced = True
                self.root.after(100, lambda: messagebox.showinfo("Game over", self.status.cget("text")))
            return
        if self.is_ai(self.state["turn"]) and not self.busy:
            delay = 500 if self.mode.get() == "cvc" else 150
            self.root.after(delay, self.start_ai)

    def start_ai(self):
        if self.busy or self.game_over() or not self.is_ai(self.state["turn"]):
            return
        self.busy = True
        self.refresh_panel()
        depth = self.depth.get()
        threading.Thread(target=self._ai_worker, args=(depth,), daemon=True).start()

    def _ai_worker(self, depth):
        try:
            self.results.put(self.engine.send(f"ai {depth}"))
        except Exception as exc:          # pragma: no cover
            self.results.put(exc)

    def poll_results(self):
        try:
            while True:
                res = self.results.get_nowait()
                self.busy = False
                if isinstance(res, Exception):
                    messagebox.showerror("Engine error", str(res))
                else:
                    self.apply(res)
        except queue.Empty:
            pass
        self.root.after(50, self.poll_results)

    def send_move(self, move):
        if self.busy:
            return
        self.apply(self.engine.send(f"move {move}"))

    # ---------------- user actions ----------------
    def human_can_move(self):
        return not (self.busy or self.game_over() or self.is_ai(self.state["turn"]))

    def on_click(self, event):
        if not self.human_can_move():
            return
        col, row = event.x // SQ, event.y // SQ
        if not (0 <= col < 8 and 0 <= row < 8):
            return
        x, y = self.view_to_board(col, row)
        sq = self.name(x, y)
        if self.selected:
            candidates = [m for m in self.state["moves"] if m[:4] == self.selected + sq]
            if candidates:
                move = candidates[0] if len(candidates) == 1 else self.ask_promotion(candidates)
                if move:
                    self.send_move(move)
                return
        p = self.piece_at(x, y)
        own = p is not None and (p.isupper() == (self.state["turn"] == "w"))
        self.selected = None if (not own or sq == self.selected) else sq
        self.redraw()

    def on_typed_move(self, _event=None):
        text = self.entry.get().strip()
        self.entry.delete(0, tk.END)
        if not text:
            return
        if not self.human_can_move():
            self.message.config(text="It is not your turn.")
            return
        self.send_move(text)      # Prolog validates it and explains illegal moves

    def ask_promotion(self, candidates):
        win = tk.Toplevel(self.root)
        win.title("Promote pawn")
        win.transient(self.root)
        win.grab_set()
        choice = {"move": None}
        ttk.Label(win, text="Promote to:", padding=8).pack()
        white = self.state["turn"] == "w"
        for letter, label in (("q", "Queen"), ("r", "Rook"), ("b", "Bishop"), ("n", "Knight")):
            move = candidates[0][:4] + letter
            if move in candidates:
                glyph = GLYPHS[letter][1 if white else 0]
                ttk.Button(win, text=f"{glyph}  {label}",
                           command=lambda m=move: (choice.update(move=m), win.destroy())
                           ).pack(fill="x", padx=10, pady=2)
        self.root.wait_window(win)
        return choice["move"]

    def new_game(self):
        if self.busy:
            self.message.config(text="Wait for the computer to finish its move.")
            return
        self.announced = False
        self.apply(self.engine.send("new"))

    def undo(self):
        if self.busy:
            return
        st = self.engine.send("undo")
        # against the computer, take back the computer's reply as well
        if self.mode.get() == "hvc" and self.is_ai(st["turn"]) and st["history"]:
            st = self.engine.send("undo")
        self.announced = False
        self.apply(st)

    def flip(self):
        self.flipped = not self.flipped
        self.redraw()

    def quit(self):
        self.engine.close()
        self.root.destroy()


def main():
    root = tk.Tk()
    try:
        engine = PrologEngine()
    except Exception as exc:
        root.withdraw()
        messagebox.showerror("Prolog Chess", str(exc))
        return
    ChessApp(root, engine)
    root.mainloop()


if __name__ == "__main__":
    main()
