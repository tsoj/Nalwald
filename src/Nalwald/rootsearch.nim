import std/[options, sequtils]
import nimchess

import search, utils, searchpos, types, hashtable, searchutils

export searchpos

func allocatedTime(params: GoParams): tuple[softLimit: Seconds, hardLimit: Seconds] =
  if params.limit.movetimeSeconds.isSome:
    return (Seconds.high, params.limit.movetimeSeconds.get.Seconds)

  let
    us = params.game.currentPosition.us
    estimatedMovesToGo = max(2, min(params.limit.movesToGo, 20))
    remainingTime =
      params.limit.timeSeconds[us].Seconds +
      params.limit.incSeconds[us].Seconds * estimatedMovesToGo

  result.softLimit = remainingTime / estimatedMovesToGo
  result.hardLimit = params.limit.timeSeconds[us].Seconds / 2

proc search*(
    params: GoParams,
    hashTable: var HashTable,
    softNodes: int = int.high,
    printUciInfo: bool = true,
): tuple[bestMove: Move, value: Value, nodes: int, depth: Effort] =
  var positionStack: PosStack
  let
    startTime = secondsSince1970()
    (softTime, hardTime) = allocatedTime(params)
    game = params.game
    position = game.startPosition.newSearchPos(positionStack, game.moves)
    legalMoves = position.legalMoves

  doAssert params.searchMoves.allIt(it in legalMoves)
  if params.searchMoves.len == 0:
    return (noMove, 0.Value, 0, 0)

  var state = SearchState(
    externalStopFlag: params.stopFlag,
    hashTable: addr hashTable,
    historyTable: newHistoryTable(),
    corrHistory: newCorrHistory(),
    stopTime: startTime + hardTime,
    countedNodes: 0,
    maxNodes: params.limit.nodes,
  )

  const depthStep = 1.0

  var
    finalBestMove = params.searchMoves[0]
    finalValue = 0.Value
    depth = 1.0

  while depth < params.limit.depth.Effort:
    depth += depthStep

    let prevNodes = state.countedNodes.float

    let bestValue = position.search(state, depth)

    let
      currNodes = state.countedNodes.float
      nps = currNodes / (secondsSince1970() - startTime).float

    if state.shouldStop:
      break

    finalBestMove = state.bestRootMove
    finalValue = bestValue

    if printUciInfo:
      sendUciInfo(
        UciInfo(
          depth: some depth.int,
          score: some bestValue.toScore,
          pv: some @[finalBestMove],
          nps: some nps.int,
          nodes: some currNodes.int,
        ),
        position,
      )

    let
      perIterMultiplier = currNodes / prevNodes
      estimatedTotalNodesByNextIter = currNodes * perIterMultiplier

    if currNodes >= softNodes.float:
      break

    if prevNodes > 0 and (
      softTime <= (estimatedTotalNodesByNextIter / nps).Seconds or
      estimatedTotalNodesByNextIter >= softNodes.float
    ):
      break

  (finalBestMove, finalValue, state.countedNodes, depth)
