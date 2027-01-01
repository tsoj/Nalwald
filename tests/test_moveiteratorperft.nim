import unittest

import nimchess

import
  Nalwald/
    [zobristkey, rootsearch, hashtable, searchutils, moveiterator, types, piecevalues]
import testdata/examplefens
import std/random

const maxNumPerftNodes {.intdefine.} = int.high

type TestPerftState = object
  hashTable: ptr HashTable
  historyTable: HistoryTable
  killerTable: KillerTable
  randState = initRand(0)

func newTestPerftState*(hashTable: ptr HashTable): TestPerftState =
  TestPerftState(hashTable: hashTable, historyTable: newHistoryTable())

func searchPerft*(
    position: SearchPos, state: var TestPerftState, depth: int, height: Ply
): int64 =
  if depth <= 0:
    return 1

  let entry = state.hashTable[].get(position.zobristKey)

  var
    bestMove = noMove
    numLegalMoves = 0

  for newPosition, move in position.treeSearchMoveIterator(
    hashMove = entry.bestMove,
    historyTable = state.historyTable,
    killer = state.killerTable.get(height),
  ):
    numLegalMoves += 1

    if depth == 1:
      result += 1
    else:
      result += newPosition.searchPerft(state, depth - 1, height + 1)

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
        state.historyTable.update(position, bestMove, depth.Effort, raisedAlpha = true)
        state.killerTable.update(height, bestMove)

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
      let perftResult =
        position.newSearchPos(stack).searchPerft(testPerftState, depth, height = 0)
      check perftResult == trueNumNodes

suite "Perft Tests with search move iterator":
  test "Perft correctness":
    testPerft(maxNodes = maxNumPerftNodes)
