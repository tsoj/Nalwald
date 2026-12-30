import types

import nimchess

import std/tables

type
  HashTableEntry* {.packed.} = object
    zobristKey: ZobristKey
    nodeType*: NodeType
    value*: Value
    depth*: Effort
    bestMove*: Move

  CountedHashTableEntry = object
    entry: HashTableEntry
    lookupCounter: int = 0

  HashTable* = object
    nonPvNodes: seq[HashTableEntry]
    hashFullCounter: int64
    pvNodes: Table[ZobristKey, CountedHashTableEntry]

const
  noEntry = HashTableEntry(
    zobristKey: 0, nodeType: allNode, value: 0.Value, depth: 0.Effort, bestMove: noMove
  )
  megaByte* = 1024 * 1024
  defaultHashSizeMB* = 16

func clear*(ht: var HashTable) =
  for entry in ht.nonPvNodes.mitems:
    entry = noEntry
  ht.hashFullCounter = 0
  ht.pvNodes.clear

func setLen*(ht: var HashTable, newLen: int) =
  ht.nonPvNodes.setLen(max(newLen, 10))
  ht.clear

func setByteSize*(ht: var HashTable, sizeInBytes: int) =
  let numEntries = sizeInBytes div sizeof(HashTableEntry)
  ht.setLen numEntries

func newHashTable*(len = 0): HashTable =
  result.nonPvNodes.setLen(len)

template isEmpty*(entry: HashTableEntry): bool =
  entry == noEntry

func age*(ht: var HashTable) =
  var used: Table[ZobristKey, CountedHashTableEntry]
  for key, entry in ht.pvNodes:
    if entry.lookupCounter > 0:
      used[key] = CountedHashTableEntry(entry: entry.entry)
  ht.pvNodes = used

func addPvNode(ht: var HashTable, entry: HashTableEntry) =
  ht.pvNodes.withValue(entry.zobristKey, node):
    if node.entry.depth > entry.depth:
      return
  ht.pvNodes[entry.zobristKey] = CountedHashTableEntry(entry: entry, lookupCounter: 1)

func addNonPvNode(ht: var HashTable, entry: HashTableEntry) =
  doAssert ht.nonPvNodes.len > 0
  let i = entry.zobristKey mod ht.nonPvNodes.len.ZobristKey

  if ht.nonPvNodes[i].isEmpty:
    ht.hashFullCounter += 1

  ht.nonPvNodes[i] = entry

func add*(
    ht: var HashTable,
    zobristKey: ZobristKey,
    nodeType: NodeType,
    value: Value,
    depth: Effort,
    bestMove: Move,
) =
  let entry = HashTableEntry(
    zobristKey: zobristKey,
    nodeType: nodeType,
    value: value,
    depth: depth,
    bestMove: bestMove,
  )

  if nodeType == pvNode:
    ht.addPvNode(entry)
  else:
    ht.addNonPvNode(entry)

func get*(ht: var HashTable, zobristKey: ZobristKey): HashTableEntry =
  ht.pvNodes.withValue(zobristKey, node):
    node.lookupCounter += 1
    return node.entry

  doAssert ht.nonPvNodes.len > 0
  let i = zobristKey mod ht.nonPvNodes.len.ZobristKey
  if not ht.nonPvNodes[i].isEmpty and zobristKey == ht.nonPvNodes[i].zobristKey:
    return ht.nonPvNodes[i]

  noEntry

func hashFull*(ht: HashTable): int =
  (ht.hashFullCounter * 1000) div ht.nonPvNodes.len
