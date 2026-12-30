import unittest

import nimchess

import
  Nalwald/[
    zobristkey, rootsearch, hashtable, pvmovestats, searchutils, moveiterator, types,
    piecevalues,
  ]
import testdata/examplefens
import std/random

const maxNumPerftNodes {.intdefine.} = int.high

type TestPerftState = object
  hashTable: ptr HashTable
  historyTable: HistoryTable
  randState = initRand(0)

func newTestPerftState*(hashTable: ptr HashTable): TestPerftState =
  TestPerftState(hashTable: hashTable, historyTable: newHistoryTable())

func searchPerft*(position: SearchPos, state: var TestPerftState, depth: int): int64 =
  if depth <= 0:
    return 1

  let
    entry = state.hashTable[].get(position.zobristKey)
    knownOrder = state.hashTable.pvMoveStats.get(position.zobristKey).movesByNodes

  var
    bestMove = noMove
    numLegalMoves = 0
    moveStats: seq[MoveStats]

  for newPosition, move in position.treeSearchMoveIterator(
    hashMove = entry.bestMove,
    historyTable = state.historyTable,
    knownOrder = knownOrder,
  ):
    numLegalMoves += 1
    moveStats.add MoveStats(
      move: move,
      nodes: state.randState.rand(1 .. 1000),
      depth: state.randState.rand(0 .. depth).Effort,
    )

    if depth == 1:
      result += 1
    else:
      result += newPosition.searchPerft(state, depth - 1)

    # Test all the search utils
    let bestValue =
      if state.randState.rand(1.0) < 0.01:
        valueCheckmate * state.randState.rand(-1 .. 1).Value
      else:
        state.randState.rand(-2 * queen.value .. 2 * queen.value).Value

    if bestMove == noMove:
      bestMove = move
    elif state.randState.rand(1.0) < 0.1:
      bestMove = move

    let
      nodeTypeRandValue = state.randState.rand(1.0)
      nodeType =
        if nodeTypeRandValue < 0.45:
          allNode
        elif nodeTypeRandValue < 0.9:
          cutNode
        else:
          pvNode

    if numLegalMoves > 0:
      doAssert bestMove != noMove

      if bestMove != noMove:
        state.hashTable[].add(
          position.zobristKey,
          nodeType = nodeType,
          value = bestValue,
          depth = depth.Effort,
          bestMove = bestMove,
        )

      if nodeType != allNode:
        state.historyTable.update(position, bestMove, depth.Effort)

  # depth 1 would need too much memory
  if depth >= 2 and state.randState.rand(1.0) < 0.1:
    state.hashTable.pvMoveStats.add(position.zobristKey, moveStats)

proc testPerft(maxNodes: int) =
  var
    hashTable = newHashTable()
    testPerftState = newTestPerftState(addr hashTable)

  hashTable.setByteSize(defaultHashSizeMB * megaByte)

  for (fen, trueNumNodesList) in perftFens:
    let position = fen.toPosition(suppressWarnings = true)

    for depth in 1 .. trueNumNodesList.len:
      let trueNumNodes = trueNumNodesList[depth - 1]

      if trueNumNodes > maxNodes:
        break

      var stack: PosStack
      let perftResult = position.newSearchPos(stack).searchPerft(testPerftState, depth)
      check perftResult == trueNumNodes

suite "Perft Tests with search move iterator":
  test "Perft correctness":
    testPerft(maxNodes = maxNumPerftNodes)
