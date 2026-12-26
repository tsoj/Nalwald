import zobristkey, types

import nimchess

type
  StackEntry* = object
    zobristKey*: ZobristKey
    lastMove*: Move ## noMove when no last move or null move

  SearchPos* {.requiresInit.} = object
    pos*: Position
    zobristKey*: ZobristKey
    stack: ref seq[StackEntry]
    stackIndex: int

func us*(position: SearchPos): Color =
  position.pos.us

func halfmoveClock*(position: SearchPos): int =
  position.pos.halfmoveClock

converter toPosition*(searchPos: SearchPos): lent Position =
  searchPos.pos

func updatedKey(key: ZobristKey, oldPos, newPos: Position): ZobristKey =
  result = key

  result =
    result xor zobristSideToMoveBitmasks[white] xor zobristSideToMoveBitmasks[black]

  result =
    result xor oldPos.enPassantTarget.ZobristKey xor newPos.enPassantTarget.ZobristKey

  for color in white .. black:
    for piece in pawn .. king:
      for square in oldPos[color, piece] xor newPos[color, piece]:
        result = result xor zobristPieceBitmasks[color][piece][square]

    for side in queenside .. kingside:
      result =
        result xor rookSourceBitmasks[oldPos.rookSource[color][side]] xor
        rookSourceBitmasks[newPos.rookSource[color][side]]

  assert result == newPos.zobristKey

func pushToStack(searchPos: SearchPos, lastMove: Move) =
  searchPos.stack[searchPos.stackIndex] =
    StackEntry(zobristKey: searchPos.zobristKey, lastMove: lastMove)

func newSearchPos(prevSearchPos: SearchPos, newPos: Position, move: Move): SearchPos =
  result = SearchPos(
    pos: newPos,
    zobristKey: prevSearchPos.zobristKey.updatedKey(prevSearchPos.pos, newPos),
    stack: prevSearchPos.stack,
    stackIndex: prevSearchPos.stackIndex + 1,
  )
  result.pushToStack(move)

func doMove*(searchPos: SearchPos, move: Move): SearchPos =
  searchPos.newSearchPos(searchPos.pos.doMove(move), move)

func doNullMove*(searchPos: SearchPos): SearchPos =
  searchPos.newSearchPos(searchPos.pos.doNullMove, noMove)

func newSearchPos*(startPosition: Position, moves: openArray[Move] = []): SearchPos =
  ## The position after playing `moves`, with a stack that is large enough to go `maxPly`
  ## moves deeper.
  result = SearchPos(
    pos: startPosition,
    zobristKey: startPosition.zobristKey,
    stack: new seq[StackEntry],
    stackIndex: 0,
  )
  result.stack[].setLen(1 + moves.len + maxPly)
  result.pushToStack(noMove)

  for move in moves:
    result = result.doMove(move)

func previous*(searchPos: SearchPos, ply: Ply = 1): lent StackEntry =
  ## The stack entry from `ply` moves ago. The current one is accessed with `ply = 0`.
  assert ply in 0 .. searchPos.stackIndex
  searchPos.stack[searchPos.stackIndex - ply]

func isRepetition*(searchPos: SearchPos): bool =
  for plies in 1 .. min(searchPos.halfmoveClock, searchPos.stackIndex):
    if searchPos.previous(plies).zobristKey == searchPos.zobristKey:
      return true
  false
