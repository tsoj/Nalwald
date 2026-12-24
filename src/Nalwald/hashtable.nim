import types

import nimchess

import std/tables

type
  HashTableEntry* {.packed.} = object
    # upper zobrist key: [34..63], node type: [32..33], value: [0..31]
    upperZobristKeyAndNodeTypeAndValue: uint64
    depth*: Effort
    bestMove*: Move

  HashTable* = object
    table: seq[HashTableEntry]
    hashFullCounter: int64

const
  noEntry = HashTableEntry(
    upperZobristKeyAndNodeTypeAndValue: 0, depth: 0.Effort, bestMove: noMove
  )
  valueBits = 32
  nodeTypeBits = 2
  valueMask = (1'u64 shl valueBits) - 1
  nodeTypeMask = (1'u64 shl nodeTypeBits) - 1
  upperZobristKeyMask = not ((1'u64 shl (valueBits + nodeTypeBits)) - 1)
  megaByte* = 1024 * 1024
  defaultHashSizeMB* = 16

static:
  doAssert sizeof(HashTableEntry) == 14
  doAssert sizeof(Value) * 8 == valueBits
  doAssert NodeType.high.uint64 <= nodeTypeMask

func value*(entry: HashTableEntry): Value =
  cast[Value]((entry.upperZobristKeyAndNodeTypeAndValue and valueMask).uint32)

func nodeType*(entry: HashTableEntry): NodeType =
  ((entry.upperZobristKeyAndNodeTypeAndValue shr valueBits) and nodeTypeMask).NodeType

func sameUpperZobristKey(a, b: uint64): bool =
  (a and upperZobristKeyMask) == (b and upperZobristKeyMask)

func clear*(ht: var HashTable) =
  for entry in ht.table.mitems:
    entry = noEntry
  ht.hashFullCounter = 0

func setLen*(ht: var HashTable, newLen: int) =
  ht.table.setLen(max(newLen, 10))
  ht.clear

func setByteSize*(ht: var HashTable, sizeInBytes: int) =
  let numEntries = sizeInBytes div sizeof(HashTableEntry)
  ht.setLen numEntries

func newHashTable*(len = 0): HashTable =
  result.table.setLen(len)

template isEmpty*(entry: HashTableEntry): bool =
  entry == noEntry

func add*(
    ht: var HashTable,
    zobristKey: ZobristKey,
    nodeType: NodeType,
    value: Value,
    depth: Effort,
    bestMove: Move,
) =
  let entry = HashTableEntry(
    upperZobristKeyAndNodeTypeAndValue:
      (zobristKey and upperZobristKeyMask) or (nodeType.uint64 shl valueBits) or
      cast[uint32](value).uint64,
    depth: depth,
    bestMove: bestMove,
  )
  assert entry.value == value
  assert entry.nodeType == nodeType
  assert sameUpperZobristKey(entry.upperZobristKeyAndNodeTypeAndValue, zobristKey)

  doAssert ht.table.len > 0
  let i = zobristKey mod ht.table.len.ZobristKey
  if ht.table[i].isEmpty:
    ht.hashFullCounter += 1
  ht.table[i] = entry

func get*(ht: var HashTable, zobristKey: ZobristKey): HashTableEntry =
  doAssert ht.table.len > 0
  let i = zobristKey mod ht.table.len.ZobristKey
  if not ht.table[i].isEmpty and
      sameUpperZobristKey(zobristKey, ht.table[i].upperZobristKeyAndNodeTypeAndValue):
    return ht.table[i]

  noEntry

func hashFull*(ht: HashTable): int =
  (ht.hashFullCounter * 1000) div ht.table.len
