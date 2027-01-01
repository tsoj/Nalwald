import zobristkey, types

import nimchess

type
  StackEntry* = object
    zobristKey*: ZobristKey
    lastMove*: Move ## noMove when no last move or null move

  PosStack* = object
    a: seq[StackEntry]

  SearchPos* {.requiresInit.} = object
    pos*: Position
    zobristKey*: ZobristKey
    pawnKey*: ZobristKey
    stack: ptr PosStack
    stackIndex: int

func us*(position: SearchPos): Color =
  position.pos.us

func halfmoveClock*(position: SearchPos): int =
  position.pos.halfmoveClock

converter toPosition*(searchPos: SearchPos): lent Position =
  searchPos.pos

func previous*(searchPos: SearchPos, ply: Ply): lent StackEntry =
  ## The stack entry from `ply` moves ago. The current one is accessed with `ply = 0`.
  assert ply in 0 .. searchPos.stackIndex
  searchPos.stack.a[searchPos.stackIndex - ply]

func previousMove*(searchPos: SearchPos, ply: Ply = 0): Move =
  ## The move from `ply` moves ago. The very last is accessed with `ply = 0`.
  ## Returns noMove if there is no such move.
  if ply <= searchPos.stackIndex:
    searchPos.previous(ply).lastMove
  else:
    noMove

func updateKeys(searchPos: var SearchPos, previous: SearchPos) =
  let changes = keyChanges(previous.pos, searchPos.pos)
  searchPos.zobristKey = previous.zobristKey xor changes.zobristKey
  searchPos.pawnKey = previous.pawnKey xor changes.pawnKey

  assert searchPos.zobristKey == searchPos.pos.zobristKey
  assert searchPos.pawnKey == searchPos.pos.pawnKey

func pushToStack(searchPos: SearchPos, lastMove: Move) =
  searchPos.stack.a[searchPos.stackIndex] =
    StackEntry(zobristKey: searchPos.zobristKey, lastMove: lastMove)

func initNextSearchPos(next: var SearchPos, previous: SearchPos, lastMove: Move) =
  assert previous.stack != nil
  next.updateKeys(previous)
  next.stack = previous.stack
  next.stackIndex = previous.stackIndex + 1
  next.pushToStack(lastMove)

func doMove*(searchPos: SearchPos, move: Move): SearchPos {.noinit.} =
  result.pos = searchPos.pos.doMove(move)
  result.initNextSearchPos(searchPos, move)

func doNullMove*(searchPos: SearchPos): SearchPos {.noinit.} =
  result.pos = searchPos.pos.doNullMove
  result.initNextSearchPos(searchPos, noMove)

func newSearchPos*(
    startPosition: Position, stack: var PosStack, moves: openArray[Move] = []
): SearchPos =
  ## The position after playing `moves`, with a stack that is large enough to go `maxPly`
  ## moves deeper. `stack` must live longer than any SearchPos derived from it.

  stack.a.setLen(1 + moves.len + maxPly)
  result = SearchPos(
    pos: startPosition,
    zobristKey: startPosition.zobristKey,
    pawnKey: startPosition.pawnKey,
    stack: addr stack,
    stackIndex: 0,
  )
  result.pushToStack(noMove)

  for move in moves:
    result = result.doMove(move)

func isRepetition*(searchPos: SearchPos): bool =
  for plies in 1 .. min(searchPos.halfmoveClock, searchPos.stackIndex):
    if searchPos.previous(plies).zobristKey == searchPos.zobristKey:
      return true
  false
