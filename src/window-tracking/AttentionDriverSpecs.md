# Attention driver — Specs

Turns the reducer's input stream into `AttentionModel` inputs, holds the model's state, and allocates the
arrival sequences the model compares. Every decision belongs to the kernel; this decides only what each event
MEANS.

The translation is the architecture. The reducer's vocabulary is shaped by where an event came from; the
model's by what it says about the user. Four groups:

- **a plain activation names an app and nothing else** — `frontProcessChanged`, never a window. When AltTab
  asked that app for the switch and is still waiting to hear where focus landed, it is
  `frontProcessChangedAwaitingAnswer`: same app, and the app's cached answer is left out of it because it
  predates the switch
- **a namer names a window of one app** — the click, and the app answering about itself. AltTab's own switch
  is not a namer: it is heard through the activation and the app's answers, like any other switch
- **an app failing to answer names nothing, and says so** — the bounded read coming back empty is
  `focusedWindowUnknown`, which is a value rather than a silence
- **everything else names nothing** — the WindowServer's order and focus family, geometry, Spaces, discovery,
  tab reads. Physical lifecycle may invalidate a dead cached wid; no physical input can name attention, so
  the rest map to an empty list rather than to a rule that refuses them.

## Rules

### What is not attention

- 808, 815, a system reshow, the z-order seed, and the Space, discovery and tab families each move nothing
  and never reach the model: physical ordering is not expressible as attention at all.

### The two levels

- Activating an app nobody has answered for asks for one read. Measured: a plain activation names no window
  from ANY source when the app's focused window did not change, and this is the one hole nothing else fills.
  While that bounded call is in flight, another activation for the same process shares it instead of
  spending another IPC or replacing its issue sequence.
- The app's own answer fronts its window once that app is in front. An answer from an app the user is not in
  is a fact about that app, not a bid for the front: recorded, not refused, and activating that app later
  lands on the window it named with no read needed.
- A cached fact retains the wid the app named and resolves it through the current tab mapping on activation,
  and whenever the current user context is read, rather than retaining a stale representative. An app
  answering with a background tab moves the tile that stands for it, while the wid the app actually named is
  reported alongside.
- An activation whose cached wid no longer has a tracked representative erases that fact and is treated as
  factless: it asks for a read rather than fronting a window the reducer cannot apply.
- The click names both levels at once, so it fronts a window of an app that has not activated yet. It is the
  only source that survives a wedged app.
- AltTab's switch moves nothing by itself (#6055): when the focus did not take, the read of the target app
  afterwards is a fact about that app, and the front stays where the OS left it. The activation the switch
  provokes arrives before the app has answered; its cached answer is the window being left, so it neither
  fronts it nor spends a read, and the answer that follows is what moves the front.
- Unknown is a value. The bounded read coming back empty is reported rather than dropped, and no guess is
  substituted from stacking.

### Process generations and ordering

- An app already running when AltTab started is registered before its first event, so it is activated
  normally (it asks for a read) rather than refused as a stale generation.
- A relaunched pid starts with no fact, so its first activation asks for a read instead of landing on the
  dead process's window.
- The read's answer carries the sequence it was ISSUED at, not the one it arrived at, so an app that spoke
  for itself in the meantime keeps the last word. This is the one place per-process monotonicity has teeth.
- A failed read releases the in-flight read, so the next factless activation of that app asks for a new
  bounded read. Once the app supplies a fact, its activations reuse it without IPC.
- Lifecycle invalidation clears a dead cached target, so the next activation reads rather than resurrecting
  an unknown wid.
- The app observer's trusted pid is not re-inferred from a wid that may be untracked or recycled.

### Settling an app's answers

The driver holds each process's latest AX answer while `AttentionEngine` waits out the settle
(`AttentionOrderSpecs.md`, Timing bounds); `takeSettled` releases an answer only if nothing from that process
superseded it.

- A run of answers (#5974) commits once, naming the window the run ended on; a lone
  answer commits itself, once.
- Processes settle independently: a talkative app does not hold up a quiet one's answer.
- A process exit drops its pending answer.
- An AX answer keeps the sequence it was stamped with on arrival, so an exact click arriving during the
  settle wins.

## Seeding the front process

The model learns which app is in front from activations. An app that was already frontmost when AltTab
started produces none, so without seeding its answers would be about a process the model does not think is
in front, and Cmd+` inside it would move nothing. `syncFrontmost` reads the front app from the model of the
world before translating an answer, which is a correction rather than a claim about the user.
