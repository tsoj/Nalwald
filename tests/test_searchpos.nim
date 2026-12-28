import std/random
import unittest

import nimchess

import Nalwald/[searchpos, zobristkey, types]
import testdata/examplefens

func searchPosPerft(searchPos: SearchPos, depth: int): int64 =
  ## Like perft, but goes through SearchPos.doMove so that the incremental
  ## zobrist keys get checked.
  if depth <= 0:
    return 1
  for move in searchPos.pos.legalMoves:
    let newSearchPos = searchPos.doMove(move)
    doAssert newSearchPos.zobristKey == newSearchPos.pos.zobristKey
    doAssert newSearchPos.pawnKey == newSearchPos.pos.pawnKey
    result += newSearchPos.searchPosPerft(depth - 1)

suite "SearchPos Tests":
  test "Incremental keys match recomputed keys during perft":
    for fen in someFens:
      let position = fen.toPosition(suppressWarnings = true)
      var stack: PosStack
      check position.newSearchPos(stack).searchPosPerft(2) == position.perft(2)

  test "Previous stack entries and repetitions":
    var stack, otherStack: PosStack
    let start = classicalStartPos.newSearchPos(stack)
    var
      position = start
      moves: seq[Move]

    for uciMove in ["g1f3", "g8f6", "f3g1", "f6g8"]:
      check not position.isRepetition
      moves.add uciMove.toMove(position)
      position = position.doMove(moves[^1])
      check position.previous(0).lastMove == moves[^1]
      check position.previous(0).zobristKey == position.zobristKey

    check position.isRepetition
    check position.previous(1).lastMove == moves[2]
    check position.previous(4).zobristKey == start.zobristKey
    check classicalStartPos.newSearchPos(otherStack, moves).isRepetition
    check position.doNullMove.previous(0).lastMove.isNoMove

  test "Repetitions match a comparison with all previous positions":
    var rng = initRand(0)

    for fen in someFens:
      let start = fen.toPosition(suppressWarnings = true)
      var stack, otherStack: PosStack
      var
        position = start.newSearchPos(stack)
        previousPositions = @[start]
        moves: seq[Move]

      for _ in 1 .. maxPly:
        let legalMoves = position.legalMoves
        if legalMoves.len == 0:
          break

        var move = rng.sample(legalMoves)
        # Often undo our last move, so that there are enough repetitions
        if moves.len >= 2 and rng.rand(1.0) < 0.5:
          for candidate in legalMoves:
            if candidate.source == moves[^2].target and
                candidate.target == moves[^2].source:
              move = candidate

        moves.add move
        position = position.doMove(move)

        var isRepetition = false
        for previousPosition in previousPositions:
          if previousPosition ~ position.pos:
            isRepetition = true
        previousPositions.add position.pos

        check position.isRepetition == isRepetition
        check start.newSearchPos(otherStack, moves).isRepetition == isRepetition

  test "Stack is large enough to go maxPly moves deeper":
    let move = "e2e4".toMove(classicalStartPos)
    var stack: PosStack
    var position = classicalStartPos.newSearchPos(stack, [move])
    for _ in 1 .. maxPly:
      position = position.doNullMove
    check position.previous(maxPly).lastMove == move
