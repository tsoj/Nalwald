import nimchess

import searchpos, piecevalues, searchutils, see

iterator treeSearchMoveIterator*(
    pos: SearchPos,
    hashMove: Move = noMove,
    historyTable: HistoryTable or tuple[] = (),
    knownOrder: seq[Move] = @[],
    doQuiets: static bool = true,
): (SearchPos, Move) =
  ## This iterator is optimized for speed and for good move ordering.
  ## It does not guarantee to list all legal moves and may include
  ## illegal moves that leave our own king in check.
  ## `knownOrder` must be empty or contain all legal moves.

  type OrderedMoveList = object
    moves: array[320, Move]
    scores: array[320, float32]
    numMoves: int

  template generateMoves(
      moveList: var OrderedMoveList, generate, scoreMove: untyped
  ): untyped =
    moveList.numMoves = pos.generate(moveList.moves)
    assert moveList.moves.len > moveList.numMoves, pos.fen

    for i in 0 ..< moveList.numMoves:
      moveList.scores[i] = scoreMove(moveList.moves[i])

  template yieldBestMoves(
      moveList: var OrderedMoveList, minScore: float32 = -Inf
  ): untyped =
    while true:
      var
        bestIndex = -1
        bestScore = minScore
      for i in 0 ..< moveList.numMoves:
        if moveList.scores[i] > bestScore:
          bestIndex = i
          bestScore = moveList.scores[i]

      if bestIndex == -1:
        break

      let move = moveList.moves[bestIndex]
      moveList.scores[bestIndex] = -Inf

      if move == hashMove:
        continue

      if pos.leavesKingInCheck(move):
        continue

      let newPos = pos.doMove move

      yield (newPos, move)

  # hash move
  if pos.isPseudoLegal(hashMove):
    yield (pos.doMove(hashMove), hashMove)

  if knownOrder.len > 0:
    for move in knownOrder:
      if move == hashMove or not pos.isPseudoLegal(move):
        continue

      if pos.leavesKingInCheck(move):
        continue

      yield (pos.doMove(move), move)
  else:
    # mostly winning captures
    template captureScore(move: Move): float32 =
      move.see(pos)

    var captures {.noinit.}: OrderedMoveList
    captures.generateMoves(generateCaptures, captureScore)
    captures.yieldBestMoves(minScore = -1.5 * pawn.value)

    # quiet moves
    if doQuiets:
      template quietScore(move: Move): float32 =
        when historyTable is HistoryTable:
          historyTable.get(pos, move)
        else:
          0.0

      var quiets {.noinit.}: OrderedMoveList
      quiets.generateMoves(generateQuiets, quietScore)
      quiets.yieldBestMoves()

    # losing captures
    captures.yieldBestMoves()
