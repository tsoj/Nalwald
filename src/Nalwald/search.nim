import std/[atomics, math]
import nimchess

import
  eval, utils, moveiterator, searchpos, types, hashtable, searchutils, piecevalues, see

func lmrDepth(depth: Effort, moveCounter: int): Effort =
  let halfLife = 35.0
  (depth * halfLife) / (halfLife + moveCounter.float) - 1.0

func futilityReduction(value: Value): Effort =
  max(0.0, value / (0.8 * pawn.value)).Effort

func nullMoveReduction(depth: Effort): Effort =
  2.0 + depth / 3.0

func ttReturnMargin(depthDifference: Effort): Value =
  max(0.0, depthDifference) * (3.0 * pawn.value)

type SearchState* = object
  externalStopFlag*: ptr Atomic[bool]
  hashTable*: ptr HashTable
  historyTable*: HistoryTable
  killerTable*: KillerTable
  corrHistory*: CorrHistory
  stopTime*: Seconds
  countedNodes*: int
  maxNodes*: int
  bestRootMove*: Move = noMove

func shouldStop*(state: SearchState): bool =
  if state.countedNodes >= state.maxNodes or
      ((state.countedNodes mod 2048) == 1107 and secondsSince1970() >= state.stopTime):
    state.externalStopFlag[].store(true)
  state.externalStopFlag[].load

func quiesce(
    position: SearchPos, state: var SearchState, alpha, beta: Value, height: Ply
): Value =
  assert alpha < beta

  state.countedNodes += 1

  if state.shouldStop:
    return -Inf

  if height >= maxPly:
    return 0.Value

  let standPat = state.corrHistory.getCorrEval(position, rawEval = position.eval)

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
    height >= maxPly or position.insufficientMaterial or position.halfmoveClock >= 100 or
    position.isRepetition
  ):
    return 0.Value

  let
    us = position.us
    ttEntry = state.hashTable[].get(position.zobristKey)
    inCheck = position.inCheck(us)

  let depth = block:
    var depth = depth

    if inCheck and depth <= 0.Effort:
      depth += 1.Effort

    # internal iterative reduction
    if ttEntry.isEmpty and depth >= 4:
      depth -= 1.Effort

    depth

  if height > 0 and not ttEntry.isEmpty:
    let margin = ttReturnMargin(depth - ttEntry.depth)
    if ttEntry.nodeType == allNode and ttEntry.value + margin <= alpha:
      return ttEntry.value
    if ttEntry.nodeType == cutNode and ttEntry.value - margin >= beta:
      return ttEntry.value

  if depth <= 0.Effort:
    return position.quiesce(state, alpha = alpha, beta = beta, height = height)

  let
    rawEval = position.eval
    staticEval = state.corrHistory.getCorrEval(position, rawEval = rawEval)

  if nextAbove(alpha) == beta and not inCheck and
      staticEval - 0.9 * pawn.value * max(0.0, depth - 1.0).Value >= beta:
    return staticEval

  # null move reduction
  if height > 0 and (ttEntry.isEmpty or ttEntry.nodeType == cutNode) and not inCheck and
      (position[king, us] or position[pawn, us]) != position[us] and
      position.previousMove() != noMove:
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
    bestMove = ttEntry.bestMove
    moveCounter = 0
    lmrMoveCounter = 0
    nodeType = allNode

  for newPosition, move in position.treeSearchMoveIterator(
    hashMove = ttEntry.bestMove,
    historyTable = state.historyTable,
    killer = state.killerTable.get(height),
  ):
    moveCounter += 1

    let givingCheck = newPosition.inCheck(newPosition.us)

    var
      newDepth = depth
      newBeta = beta

    if not givingCheck:
      if moveCounter >= 4 and not move.isTactical:
        newDepth = lmrDepth(newDepth, lmrMoveCounter)
        lmrMoveCounter += 1

        if newDepth <= 0:
          break

      if moveCounter >= 2 and newDepth > 0:
        newDepth -= futilityReduction(alpha - staticEval - move.see(position))

        if newDepth <= 0:
          continue

    if moveCounter > 1:
      newBeta = nextAbove alpha

    var value = -newPosition.alphabeta(
      state,
      alpha = -newBeta,
      beta = -alpha,
      depth = newDepth - 1.Effort,
      height = height + 1,
    )

    # re-search with full window and full depth
    if (value > alpha and newDepth < depth) or (value >= newBeta and newBeta < beta):
      value = -newPosition.alphabeta(
        state,
        alpha = -beta,
        beta = -alpha,
        depth = depth - 1.Effort,
        height = height + 1,
      )

    if value > bestValue:
      bestValue = value

      if height == 0 and not state.shouldStop:
        state.bestRootMove = move

    if value > alpha:
      nodeType = pvNode
      alpha = value
      bestMove = move
    else:
      state.historyTable.update(position, move, depth, raisedAlpha = false)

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

  if not state.shouldStop:
    state.hashTable[].add(
      position.zobristKey,
      nodeType = nodeType,
      value = bestValue,
      depth = depth,
      bestMove = bestMove,
    )

    if nodeType != allNode:
      state.historyTable.update(position, bestMove, depth, raisedAlpha = true)
      state.killerTable.update(height, bestMove)

    if moveCounter > 0 and not bestMove.isTactical:
      state.corrHistory.update(
        position,
        rawEval = rawEval,
        searchEval = bestValue,
        nodeType = nodeType,
        depth = depth,
      )

  return bestValue

func search*(position: SearchPos, state: var SearchState, depth: Effort): Value =
  let ttEntry = state.hashTable[].get(position.zobristKey)

  var
    estimatedValue = if ttEntry.isEmpty: 0.Value else: ttEntry.value
    alphaOffset = 0.1 * pawn.value
    betaOffset = 0.1 * pawn.value

  # growing alpha beta window
  while not state.shouldStop:
    var
      alpha = estimatedValue - alphaOffset
      beta = estimatedValue + betaOffset

    # float checkmate values are too large for the offsets to make a difference
    if estimatedValue.abs >= valueCheckmate:
      alpha = -Inf
      beta = Inf

    result =
      position.alphabeta(state, alpha = alpha, beta = beta, depth = depth, height = 0)

    estimatedValue = result
    if result <= alpha:
      alphaOffset *= 2.0
    elif result >= beta:
      betaOffset *= 2.0
    else:
      break
