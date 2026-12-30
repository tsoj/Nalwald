import types

import nimchess

import std/[algorithm, math, stats, tables]

type
  MoveStats* = object
    move*: Move
    nodes*: int
    depth*: Effort

  CountedMoveStats = object
    moveStats: seq[MoveStats]
    lookupCounter: int

  PvMoveStatsTable* = object
    pvNodes: Table[ZobristKey, CountedMoveStats]

func clear*(table: var PvMoveStatsTable) =
  table.pvNodes.clear

func age*(table: var PvMoveStatsTable) =
  var deleteQueue: seq[ZobristKey]
  for key, node in table.pvNodes.mpairs:
    if node.lookupCounter <= 0:
      deleteQueue.add(key)
    else:
      node.lookupCounter = 0
  for key in deleteQueue:
    table.pvNodes.del(key)

func add*(
    table: var PvMoveStatsTable, zobristKey: ZobristKey, moveStats: seq[MoveStats]
) =
  table.pvNodes[zobristKey] = CountedMoveStats(moveStats: moveStats, lookupCounter: 1)

func get*(table: var PvMoveStatsTable, zobristKey: ZobristKey): seq[MoveStats] =
  table.pvNodes.withValue(zobristKey, node):
    node.lookupCounter += 1
    return node.moveStats

func logNodesPerDepth(moveStats: seq[MoveStats]): float =
  # ln(nodes) = intercept + slope * depth
  var model: RunningRegress
  for stats in moveStats:
    model.push(stats.depth.float, ln(stats.nodes.float))

  if model.x_stats.variance > 0.0: model.slope else: 0.0

func movesByNodes*(moveStats: seq[MoveStats]): seq[Move] =
  let slope = moveStats.logNodesPerDepth

  func normalizedLogNodes(stats: MoveStats): float =
    ln(stats.nodes.float) - slope * stats.depth.float

  let sortedStats = moveStats.sortedByIt(-it.normalizedLogNodes)
  for stats in sortedStats:
    result.add stats.move
