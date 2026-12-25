import std/[atomics, options, sequtils, math]
import nimchess

import
  eval, utils, moveiterator, searchpos, types, hashtable, searchutils, piecevalues, see

export searchpos

func lmrDepth(depth: Effort, moveCounter: int): Effort =
  let halfLife = 35.0
  (depth * halfLife) / (halfLife + moveCounter.float) - 1.0

func futilityReduction(value: Value): Effort =
  max(0.0, value / (0.8 * pawn.value)).Effort

func nullMoveReduction(depth: Effort): Effort =
  2.0 + depth / 3.0

type SearchState = object
  externalStopFlag: ptr Atomic[bool]
  hashTable: ptr HashTable
  gameHistory: GameHistory
  historyTable: HistoryTable
  stopTime: Seconds
  countedNodes: int
  maxNodes: int
  bestRootMove: Move = noMove

func shouldStop(state: SearchState): bool =
  if state.countedNodes >= state.maxNodes or
      ((state.countedNodes mod 2048) == 1107 and secondsSince1970() >= state.stopTime):
    state.externalStopFlag[].store(true)
  state.externalStopFlag[].load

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
  result.hardLimit = remainingTime / 4

func quiesce(
    position: SearchPos, state: var SearchState, alpha, beta: Value, height: Ply
): Value =
  assert alpha < beta

  state.countedNodes += 1

  if state.shouldStop:
    return -Inf

  if height >= maxPly:
    return 0.Value

  let standPat = position.eval

  var
    alpha = alpha
    bestValue = standPat

  if standPat >= beta:
    return standPat
  if standPat > alpha:
    alpha = standPat

  for newPosition, move in position.treeSearchMoveIterator(doQuiets = false):
    let seeEval = standPat + move.see(position)

    # delta pruning
    if seeEval + 0.5 * pawn.value < alpha:
      # return instead of just continue, as later captures must have lower SEE value
      return bestValue

    # fail-high delta pruning
    if seeEval - 0.8 * pawn.value >= beta:
      return seeEval - 0.8 * pawn.value

    let value = -newPosition.quiesce(state, alpha = -beta, beta = -alpha, height + 1)

    if value > bestValue:
      bestValue = value
    if value >= beta:
      return bestValue
    if value > alpha:
      alpha = value

  bestValue

func alphabeta(
    position: SearchPos,
    state: var SearchState,
    alpha, beta: Value,
    depth: Effort,
    height: Ply,
): Value =
  doAssert alpha < beta, $alpha & ", " & $beta

  state.countedNodes += 1

  if state.shouldStop:
    return -Inf

  if height > 0 and (
    height > maxPly or position.insufficientMaterial or position.halfmoveClock >= 100 or
    state.gameHistory.checkForRepetitionAndAdd(position, height)
  ):
    return 0.Value

  let
    us = position.us
    entry = state.hashTable[].get(position.zobristKey)

  if height > 0 and not entry.isEmpty and depth <= entry.depth:
    if entry.nodeType != cutNode and entry.value <= alpha:
      return entry.value
    if entry.nodeType != allNode and entry.value >= beta:
      return entry.value

  if depth <= 0.Effort:
    return position.quiesce(state, alpha = alpha, beta = beta, height = height)

  let inCheck = position.inCheck(us)

  # null move reduction
  if height > 0 and (entry.isEmpty or entry.nodeType == cutNode) and not inCheck and
      (position[king, us] or position[pawn, us]) != position[us]:
    let value = -position.doNullMove.alphabeta(
      state,
      alpha = -beta,
      beta = nextAbove -beta,
      depth = depth - nullMoveReduction(depth),
      height = height + 1,
    )

    if value >= beta:
      return value

  var
    alpha = alpha
    bestValue = -Inf
    bestMove = noMove
    moveCounter = 0
    lmrMoveCounter = 0
    nodeType = allNode

  let staticEval = position.eval

  for newPosition, move in position.treeSearchMoveIterator(
    hashMove = entry.bestMove, historyTable = state.historyTable
  ):
    moveCounter += 1

    let givingCheck = newPosition.inCheck(newPosition.us)

    var newDepth = depth

    if not givingCheck:
      if moveCounter >= 4 and not move.isTactical:
        newDepth = lmrDepth(newDepth, lmrMoveCounter)
        lmrMoveCounter += 1

      if moveCounter >= 2 and newDepth > 0:
        newDepth -= futilityReduction(alpha - staticEval - move.see(position))

    var value = -newPosition.alphabeta(
      state,
      alpha = -beta,
      beta = -alpha,
      depth = newDepth - 1.Effort,
      height = height + 1,
    )

    # re-search with full window and full depth
    if value > alpha and newDepth < depth:
      newDepth = depth
      value = -newPosition.alphabeta(
        state,
        alpha = -beta,
        beta = -alpha,
        depth = newDepth - 1.Effort,
        height = height + 1,
      )

    if value > bestValue:
      bestValue = value
      bestMove = move

      if height == 0 and not state.shouldStop:
        state.bestRootMove = move

    if value > alpha:
      nodeType = pvNode
      alpha = value

    if value >= beta:
      nodeType = cutNode
      break

  if moveCounter == 0:
    # checkmate
    if position.inCheck(us):
      bestValue = -(height.checkmateValue)
    # stalemate
    else:
      bestValue = 0.Value

  if bestMove != noMove and not state.shouldStop:
    state.hashTable[].add(
      position.zobristKey,
      nodeType = nodeType,
      value = bestValue,
      depth = depth,
      bestMove = bestMove,
    )

    if nodeType != allNode:
      state.historyTable.update(position, bestMove, depth)

  return bestValue

proc search*(
    params: GoParams,
    hashTable: var HashTable,
    softNodes: int = int.high,
    printUciInfo: bool = true,
): tuple[bestMove: Move, value: Value, nodes: int, depth: Effort] =
  let
    position = params.game.currentPosition.searchPos
    legalMoves = position.legalMoves
    startTime = secondsSince1970()
    (softTime, hardTime) = allocatedTime(params)

  doAssert params.searchMoves.allIt(it in legalMoves)
  if params.searchMoves.len == 0:
    return (noMove, 0.Value, 0, 0)

  var state = SearchState(
    externalStopFlag: params.stopFlag,
    hashTable: addr hashTable,
    gameHistory: newGameHistory(params.game),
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

    let bestValue =
      position.alphabeta(state, alpha = -Inf, beta = Inf, depth = depth, height = 0)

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
