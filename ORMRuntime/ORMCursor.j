/*
 * ORMCursor.j
 * ORMKit for Cappuccino
 *
 * Translated from ORMKit's ORMRuntime/ORMCursor.m.
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A plan read as a tree of cursors (ORMKit's docs/CURSORS.md): each gives
// the next batch of what it reads, and is asked for more. The backends
// build the leaves and evaluate on their own objects; the rest is here.
//
// A cursor (ORMKit's ORMCursor protocol) answers -next:completion:, up to
// count more objects (fewer where something is left out, or at the end),
// calling completion(batch, error) before it returns (a store's) or later
// (a service's), and -atEnd.
//
// What evaluates on a backend's objects, a batch at a time (ORMKit's
// ORMBatchEvaluator) has answers set while it is (-setAnswers:), and
// answers -keeps: (whether the object meets what the read could not ask)
// and -rowsOf: (its rows: an ORMTuple for each way it meets the
// conditions).
//
// What gives pages of a plan's rows (ORMKit's ORMPageSource: a page reader,
// a union, a cursor of an OData request's) answers
// -nextPage:completion:, calling completion(page, error) with an
// ORMQueryResult, and -atEnd.

@import <Foundation/Foundation.j>
@import "ORMQueryPlan.j"
@import "ORMTuple.j"
@import "ORMQueryInterpreter.j"

/* A set of keys (a tuple's, a row's), and how many it has. */
var ORMKeySet = function()
{
    return { keys: {}, count: 0 };
};

var ORMKeySetHas = function(set, key)
{
    return set != nil && set.keys.hasOwnProperty(key);
};

var ORMKeySetAdd = function(set, key)
{
    if (!set.keys.hasOwnProperty(key))
    {
        set.keys[key] = true;
        set.count++;
    }
};

/* What a cursor gives: the objects read, as the backend has them, and what
   was read for them by name (a bag's tuples by group, a join's objects),
   which their conditions and rows are evaluated with. */
@implementation ORMBatch : CPObject
{
    CPArray      _objects @accessors(readonly, getter=objects);
    CPDictionary _answers @accessors(readonly, getter=answers);
}

/* The next batch of a cursor whose completion is called before it returns
   (a store's); nil, and why, when it fails or would answer later. */
+ (ORMBatch)batchNowFrom:(id)cursor count:(int)count error:(@ref)error
{
    var state = { answered: NO, batch: nil, error: nil };

    [cursor next:count completion:function(batch, why)
    {
        state.batch = batch;
        state.error = why;
        state.answered = YES;
    }];

    if (!state.answered)
        state.error = [CPError errorWithDomain:ORMQueryPlanErrorDomain code:3
                                      userInfo:@{ CPLocalizedDescriptionKey: @"A cursor that should answer at once did not." }];

    if (state.batch == nil && error)
        @deref(error) = state.error;

    return state.batch;
}

+ (ORMBatch)batchWithObjects:(CPArray)objects answers:(CPDictionary)answers
{
    var batch = [[self alloc] init];

    batch._objects = [objects copy] || [];
    batch._answers = [answers copy] || @{};

    return batch;
}

/* The same answers, of these objects. */
- (ORMBatch)batchWithObjects:(CPArray)objects
{
    return [ORMBatch batchWithObjects:objects answers:_answers];
}

/* These objects, one more answer. */
- (ORMBatch)batchAnswering:(CPString)name with:(id)answer
{
    var answers = [CPMutableDictionary dictionaryWithDictionary:_answers];

    [answers setObject:answer != nil ? answer : [CPNull null] forKey:name];

    return [ORMBatch batchWithObjects:_objects answers:answers];
}

@end

#pragma mark Filter

/* The input's objects the evaluator keeps. */
@implementation ORMFilterCursor : CPObject
{
    id _input;
    id _evaluator;
}

- (id)initWithInput:(id)input evaluator:(id)evaluator
{
    if (self = [super init])
    {
        _input = input;
        _evaluator = evaluator;
    }

    return self;
}

- (BOOL)atEnd
{
    return [_input atEnd];
}

- (void)next:(int)count completion:(Function)completion
{
    [_input next:count completion:function(batch, error)
    {
        [self filter:batch error:error completion:completion];
    }];
}

/* The input's batch, its objects the evaluator keeps. */
- (void)filter:(ORMBatch)batch error:(CPError)error completion:(Function)completion
{
    if (batch == nil)
        return completion(nil, error);

    var kept = [],
        objects = [batch objects];

    [_evaluator setAnswers:[batch answers]];

    for (var i = 0; i < objects.length; i++)
        if ([_evaluator keeps:objects[i]])
            kept.push(objects[i]);

    [_evaluator setAnswers:nil];

    completion([batch batchWithObjects:kept], nil);
}

@end

#pragma mark Bound joins

/* Each batch of the input, with what the read answered for it under the
   name: a bound join (ORMKit's docs/CURSORS.md). The scope is a
   function(batch) answering the values the read is for (nil, the batch has
   nothing the read needs); the read a function(values, done), calling
   done(answer, error); without a scope, it is read once for all. */
@implementation ORMBindJoinCursor : CPObject
{
    id       _input;
    CPString _name;
    Function _scope;
    Function _read;
    /* Without a scope, what was read once. */
    id       _whole;
}

- (id)initWithInput:(id)input name:(CPString)name scope:(Function)scope read:(Function)read
{
    if (self = [super init])
    {
        _input = input;
        _name = name;
        _scope = scope;
        _read = read;
    }

    return self;
}

- (BOOL)atEnd
{
    return [_input atEnd];
}

- (void)next:(int)count completion:(Function)completion
{
    [_input next:count completion:function(batch, error)
    {
        [self join:batch error:error completion:completion];
    }];
}

/* What the read answers for the input's batch, with it. */
- (void)join:(ORMBatch)batch error:(CPError)error completion:(Function)completion
{
    if (batch == nil)
        return completion(nil, error);

    if (!([[batch objects] count] > 0))
        return completion(batch, nil);

    if (_scope == nil && _whole != nil)
        return completion([batch batchAnswering:_name with:_whole], nil);

    var values = _scope != nil ? _scope(batch) : nil;

    _read(values, function(answer, failed)
    {
        [self answered:answer error:failed of:batch completion:completion];
    });
}

- (void)answered:(id)answer error:(CPError)failed of:(ORMBatch)batch completion:(Function)completion
{
    if (answer == nil)
        return completion(nil, failed);

    if (_scope == nil)
        _whole = answer;

    completion([batch batchAnswering:_name with:answer], nil);
}

@end

#pragma mark Pages

/* Two rows in the sort columns' order ([column index, ascending] each), as
   a page reader sorts them: a missing value first, values of one kind by
   their own order, others by their descriptions. */
function ORMCompareRowsBy(/* CPArray */ a, /* CPArray */ b, /* CPArray */ sortColumns)
{
    for (var i = 0; i < sortColumns.length; i++)
    {
        var by = sortColumns[i],
            x = a[by[0]],
            y = b[by[0]],
            xNone = x == nil || x === [CPNull null],
            yNone = y == nil || y === [CPNull null],
            order = CPOrderedSame;

        if (xNone || yNone)
            order = xNone === yNone ? CPOrderedSame : xNone ? CPOrderedAscending : CPOrderedDescending;
        else
        {
            var xKind = ORMPlanCompareRank(x),
                yKind = ORMPlanCompareRank(y);

            if (xKind === yKind && xKind < 3)
                order = ORMPlanOrder(x, y);
            else if (xKind === 3 && yKind === 3 && x.isa === y.isa && [x respondsToSelector:@selector(compare:)])
                order = [x compare:y];
            else
                order = [ORMPlanSaid(x) compare:ORMPlanSaid(y)];
        }

        if (order !== CPOrderedSame)
            return ORMPlanBool(by[1]) ? order : -order;
    }

    return CPOrderedSame;
}

/* Pages of the input's objects and their rows, no tuple twice. */
@implementation ORMPageReader : CPObject
{
    id      _input;
    id      _evaluator;
    CPArray _titles;
    Object  _given;
    /* In order: the last object's rows. */
    Object  _previous;
    /* Sorting: each row read, [its object, the row], until all are; then
       in order, and how many are given. */
    CPArray _owned;
    BOOL    _sorted;
    int     _taken;

    /* Whether rows of different objects can never be the same tuple (the
       rows list the object read): then an object's rows are compared with
       its own only, and none is kept from one object to the next. NO by
       default: every row given is kept, across pages. */
    BOOL    _objectsApart @accessors(property=objectsApart);
    /* Whether equal rows are of objects one after another (the input is in
       the rows' order): then only the last object's rows are kept. NO by
       default. */
    BOOL    _rowsInOrder  @accessors(property=rowsInOrder);
    /* The rows' order where the input is not in it (-[ORMQueryPlan
       rowSortColumns]): [a column's index, ascending] each. Then the whole
       input is read at the first page, its rows sorted, and each page is
       size of them, with their objects. Empty by default. */
    CPArray _sortColumns  @accessors(property=sortColumns);
}

- (id)initWithInput:(id)input evaluator:(id)evaluator columnTitles:(CPArray)titles
{
    if (self = [super init])
    {
        _input = input;
        _evaluator = evaluator;
        _titles = [titles copy];
        _given = ORMKeySet();
        _sortColumns = [];
        _taken = 0;
    }

    return self;
}

- (BOOL)atEnd
{
    if ([_sortColumns count] > 0)
        return _sorted && _taken >= [_owned count];

    return [_input atEnd];
}

/* How many rows are kept to give none twice. */
- (int)rowsKept
{
    return _given.count + (_previous != nil ? _previous.count : 0);
}

/* The batch's objects and rows, with its answers, added to the page. */
- (void)take:(ORMBatch)batch objects:(CPArray)objects rows:(CPArray)rows
{
    var batchObjects = [batch objects];

    [_evaluator setAnswers:[batch answers]];

    for (var i = 0; i < batchObjects.length; i++)
    {
        var object = batchObjects[i],
            own = _objectsApart || _rowsInOrder,
            given = own ? ORMKeySet() : _given,
            tuples = [_evaluator rowsOf:object];

        for (var t = 0; t < tuples.length; t++)
        {
            var tuple = tuples[t],
                key = [tuple key];

            if (!ORMKeySetHas(given, key) && !(_rowsInOrder && !_objectsApart && ORMKeySetHas(_previous, key)))
            {
                /* The row given: its values, a plain array. */
                rows.push([tuple values]);

                if (_owned != nil)
                    _owned.push([object, tuple]);
            }

            ORMKeySetAdd(given, key);
        }

        if (_rowsInOrder && !_objectsApart && given.count > 0)
            _previous = given;
    }

    [_evaluator setAnswers:nil];
    [objects addObjectsFromArray:batchObjects];
}

/* Batches until the page has its objects or the input is at its end: in a
   loop while the input answers at once, from its completion when it
   answers later. */
- (void)fill:(CPArray)objects rows:(CPArray)rows size:(int)size completion:(Function)completion
{
    while (objects.length < size && ![_input atEnd])
    {
        var state = { answered: NO, returned: NO, batch: nil, error: nil };

        [_input next:size - objects.length completion:function(batch, error)
        {
            [self answered:batch error:error state:state objects:objects rows:rows size:size completion:completion];
        }];

        state.returned = YES;

        /* Its completion goes on. */
        if (!state.answered)
            return;

        if (state.batch == nil)
            return completion(nil, state.error);

        [self take:state.batch objects:objects rows:rows];
    }

    completion([ORMQueryResult resultWithObjects:objects columnTitles:_titles rows:rows], nil);
}

/* A batch the input gave: at once, for the loop to take; later, taken
   here and the page filled on. */
- (void)answered:(ORMBatch)batch error:(CPError)error state:(Object)state objects:(CPArray)objects rows:(CPArray)rows size:(int)size
      completion:(Function)completion
{
    state.answered = YES;
    state.batch = batch;
    state.error = error;

    if (!state.returned)
        return;

    if (batch == nil)
        return completion(nil, error);

    [self take:batch objects:objects rows:rows];
    [self fill:objects rows:rows size:size completion:completion];
}

/* The next size of the sorted rows, with their objects. */
- (ORMQueryResult)sortedPage:(int)size
{
    var end = MIN(_taken + size, _owned.length),
        objects = [],
        rows = [];

    for (var i = _taken; i < end; i++)
    {
        var owned = _owned[i];

        if (objects.indexOf(owned[0]) === -1)
            objects.push(owned[0]);

        rows.push([owned[1] values]);
    }

    _taken = end;

    return [ORMQueryResult resultWithObjects:objects columnTitles:_titles rows:rows];
}

- (void)nextPage:(int)size completion:(Function)completion
{
    size = MAX(size, 1);

    if (!([_sortColumns count] > 0))
        return [self fill:[] rows:[] size:size completion:completion];

    if (_sorted)
        return completion([self sortedPage:size], nil);

    /* All of it first, then sorted. */
    _owned = [];
    [self readAll:size completion:completion];
}

/* The input read to its end, a batch at a time; then the rows sorted and
   the first page given. */
- (void)readAll:(int)size completion:(Function)completion
{
    [self fill:[] rows:[] size:256 completion:function(page, error)
    {
        [self read:page error:error size:size completion:completion];
    }];
}

- (void)read:(ORMQueryResult)page error:(CPError)error size:(int)size completion:(Function)completion
{
    if (page == nil)
        return completion(nil, error);

    if (![_input atEnd])
        return [self readAll:size completion:completion];

    var columns = _sortColumns;

    _owned.sort(function(a, b) { return ORMCompareRowsBy([a[1] values], [b[1] values], columns); });
    _sorted = YES;
    completion([self sortedPage:size], nil);
}

@end

#pragma mark A union

/* Whether the row has none at each of the columns. */
var ORMRowHasNoneAt = function(row, columns)
{
    for (var i = [columns firstIndex]; i !== CPNotFound; i = [columns indexGreaterThanIndex:i])
        if (i < row.length && row[i] !== [CPNull null])
            return NO;

    return YES;
};

/* The row's values but those at the columns. */
var ORMRowWithout = function(row, columns)
{
    var rest = [];

    for (var i = 0; i < row.length; i++)
        if (![columns containsIndex:i])
            rest.push(row[i]);

    return rest;
};

/* A union under a maybe's rows, all of them: those with none at the outer
   columns only where no row with the other columns the same has some. */
function ORMOuterRows(/* CPArray */ rows, /* CPIndexSet */ outer)
{
    var reached = ORMKeySet(),
        kept = [];

    for (var i = 0; i < rows.length; i++)
        if (!ORMRowHasNoneAt(rows[i], outer))
            ORMKeySetAdd(reached, ORMTupleKeyOf(ORMRowWithout(rows[i], outer)));

    for (var i = 0; i < rows.length; i++)
        if (!ORMRowHasNoneAt(rows[i], outer) || !ORMKeySetHas(reached, ORMTupleKeyOf(ORMRowWithout(rows[i], outer))))
            kept.push(rows[i]);

    return kept;
}

/* A union's pages (-[ORMQueryPlan variants]), however its variants are
   read: their rows together, none twice. Not sorted, a variant's after
   another's; sorted (-[ORMQueryPlan rowSortColumns]), their rows merged,
   each variant's in the union's order already, a page of each read as its
   rows are taken. Under a maybe (-[ORMQueryPlan outerColumns]), a row with
   none at those columns is given only where no variant finds some for the
   others, so at the end; sorted, all its rows are read first. A page's
   objects are those its variants read for it. */
@implementation ORMUnionReader : CPObject
{
    CPArray    _variants;
    CPArray    _titles;
    CPArray    _sortColumns;
    CPIndexSet _outerColumns;
    /* The rows given so far; not sorted, the variant being read. */
    Object     _given;
    int        _variant;
    /* Sorted: each variant's rows read and not yet given, and the objects
       read since the last page. */
    CPArray    _pending;
    CPArray    _pendingObjects;
    /* Under a maybe: its rows with none at the outer columns held, the
       other columns of those with some, and whether the held ones are
       given. Sorted, all its rows, and how many are given. */
    CPArray    _held;
    Object     _heldKeys;
    Object     _reached;
    BOOL       _flushed;
    CPArray    _drained;
    CPArray    _drainedObjects;
    int        _taken;
}

- (id)initWithVariants:(CPArray)variants columnTitles:(CPArray)titles sortColumns:(CPArray)sortColumns outerColumns:(CPIndexSet)outerColumns
{
    if (self = [super init])
    {
        _variants = [variants copy];
        _titles = [titles copy];
        _sortColumns = [sortColumns copy] || [];
        _outerColumns = [outerColumns count] > 0 ? [outerColumns copy] : nil;
        _given = ORMKeySet();
        _variant = 0;
        _pending = [];

        for (var i = 0; i < variants.length; i++)
            _pending.push([]);

        _pendingObjects = [];
        _held = [];
        _heldKeys = ORMKeySet();
        _reached = ORMKeySet();
        _taken = 0;
    }

    return self;
}

/* Objects added to an ordered set's, each once. */
- (void)addObjects:(CPArray)objects to:(CPArray)ordered
{
    for (var i = 0; i < objects.length; i++)
        if (![ordered containsObject:objects[i]])
            ordered.push(objects[i]);
}

/* Whether the union gives the row now: not given before; under a maybe,
   one with none at the outer columns held till its variants are read. */
- (BOOL)admits:(CPArray)row
{
    if (_outerColumns != nil)
    {
        var key = ORMTupleKeyOf(ORMRowWithout(row, _outerColumns));

        if (ORMRowHasNoneAt(row, _outerColumns))
        {
            if (!ORMKeySetHas(_reached, key) && !ORMKeySetHas(_heldKeys, key))
            {
                ORMKeySetAdd(_heldKeys, key);
                _held.push(row);
            }

            return NO;
        }

        ORMKeySetAdd(_reached, key);
    }

    var rowKey = ORMTupleKeyOf(row);

    if (ORMKeySetHas(_given, rowKey))
        return NO;

    ORMKeySetAdd(_given, rowKey);

    return YES;
}

/* The rows held that no row with some reached, once the variants are read. */
- (CPArray)flushHeld
{
    var rows = [];

    for (var i = 0; i < _held.length; i++)
    {
        var row = _held[i],
            rowKey = ORMTupleKeyOf(row);

        if (!ORMKeySetHas(_reached, ORMTupleKeyOf(ORMRowWithout(row, _outerColumns))) && !ORMKeySetHas(_given, rowKey))
        {
            ORMKeySetAdd(_given, rowKey);
            rows.push(row);
        }
    }

    _held = [];
    _flushed = YES;

    return rows;
}

/* Whether each variant is read to its end, the one being read moved on. */
- (BOOL)variantsDone
{
    while (_variant < _variants.length && [_variants[_variant] atEnd])
        _variant++;

    return _variant >= _variants.length;
}

- (BOOL)atEnd
{
    if (_outerColumns != nil && _sortColumns.length > 0)
        return _drained != nil && _taken >= _drained.length;

    if (_sortColumns.length > 0)
    {
        for (var i = 0; i < _variants.length; i++)
            if (_pending[i].length > 0 || ![_variants[i] atEnd])
                return NO;

        return YES;
    }

    return [self variantsDone] && (_outerColumns == nil || _flushed);
}

- (void)nextPage:(int)size completion:(Function)completion
{
    size = MAX(size, 1);

    if (_sortColumns.length > 0 && _outerColumns != nil)
    {
        if (_drained != nil)
            completion([self drainedPage:size], nil);
        else
            [self drain:[] objects:[] size:size completion:completion];
    }
    else if (_sortColumns.length > 0)
        [self merge:[] size:size completion:completion];
    else
        [self nextInTurn:size completion:completion];
}

/* Not sorted: the next page of the variant being read, the rows given
   before left out; at the end, the rows held. */
- (void)nextInTurn:(int)size completion:(Function)completion
{
    if ([self variantsDone])
    {
        var rows = _outerColumns != nil && !_flushed ? [self flushHeld] : [];

        return completion([ORMQueryResult resultWithObjects:[] columnTitles:_titles rows:rows], nil);
    }

    [_variants[_variant] nextPage:size completion:function(page, error)
    {
        [self tookInTurn:page error:error size:size completion:completion];
    }];
}

- (void)tookInTurn:(ORMQueryResult)page error:(CPError)error size:(int)size completion:(Function)completion
{
    if (page == nil)
        return completion(nil, error);

    var rows = [],
        pageRows = [page rows];

    for (var i = 0; i < pageRows.length; i++)
        if ([self admits:pageRows[i]])
            rows.push(pageRows[i]);

    if ([[page objects] count] > 0 || rows.length > 0)
        completion([ORMQueryResult resultWithObjects:[page objects] columnTitles:_titles rows:rows], nil);
    else
        [self nextInTurn:size completion:completion];
}

/* Sorted: the variants' rows merged, the least first, none twice, until
   the page is full or they end; a variant whose rows are all taken read
   on first. */
- (void)merge:(CPArray)rows size:(int)size completion:(Function)completion
{
    while (rows.length < size)
    {
        var least = nil,
            from = nil;

        for (var i = 0; i < _variants.length; i++)
        {
            var waiting = _pending[i],
                variant = _variants[i];

            if (waiting.length === 0 && ![variant atEnd])
                return [self read:variant into:waiting rows:rows size:size completion:completion];

            var head = waiting.length > 0 ? waiting[0] : nil;

            if (head != nil && (least == nil || ORMCompareRowsBy(head, least, _sortColumns) === CPOrderedAscending))
            {
                least = head;
                from = waiting;
            }
        }

        if (least == nil)
            break;

        from.shift();

        var key = ORMTupleKeyOf(least);

        if (!ORMKeySetHas(_given, key))
        {
            ORMKeySetAdd(_given, key);
            rows.push(least);
        }
    }

    var objects = _pendingObjects;

    _pendingObjects = [];
    completion([ORMQueryResult resultWithObjects:objects columnTitles:_titles rows:rows], nil);
}

/* A page of a variant whose rows are all taken, then the merge on. */
- (void)read:(id)variant into:(CPArray)waiting rows:(CPArray)rows size:(int)size completion:(Function)completion
{
    [variant nextPage:size completion:function(page, error)
    {
        [self took:page error:error into:waiting rows:rows size:size completion:completion];
    }];
}

- (void)took:(ORMQueryResult)page error:(CPError)error into:(CPArray)waiting rows:(CPArray)rows size:(int)size completion:(Function)completion
{
    if (page == nil)
        return completion(nil, error);

    [self addObjects:[page objects] to:_pendingObjects];
    [waiting addObjectsFromArray:[page rows]];
    [self merge:rows size:size completion:completion];
}

/* Sorted under a maybe: all its rows read first (a row held may be given
   only at the end), then sorted, and the first page given. */
- (void)drain:(CPArray)rows objects:(CPArray)objects size:(int)size completion:(Function)completion
{
    if ([self variantsDone])
    {
        var columns = _sortColumns;

        [rows addObjectsFromArray:[self flushHeld]];
        _drained = rows.slice().sort(function(a, b) { return ORMCompareRowsBy(a, b, columns); });
        _drainedObjects = objects;
        _taken = 0;

        return completion([self drainedPage:size], nil);
    }

    [_variants[_variant] nextPage:256 completion:function(page, error)
    {
        [self drained:page error:error rows:rows objects:objects size:size completion:completion];
    }];
}

- (void)drained:(ORMQueryResult)page error:(CPError)error rows:(CPArray)rows objects:(CPArray)objects size:(int)size
     completion:(Function)completion
{
    if (page == nil)
        return completion(nil, error);

    [self addObjects:[page objects] to:objects];

    var pageRows = [page rows];

    for (var i = 0; i < pageRows.length; i++)
        if ([self admits:pageRows[i]])
            rows.push(pageRows[i]);

    [self drain:rows objects:objects size:size completion:completion];
}

- (ORMQueryResult)drainedPage:(int)size
{
    var end = MIN(_taken + size, _drained.length),
        rows = _drained.slice(_taken, end),
        objects = _taken === 0 ? _drainedObjects : [];

    _taken = end;

    return [ORMQueryResult resultWithObjects:objects columnTitles:_titles rows:rows];
}

@end

/* The order a Scan reads in, made total by the entity's key, and where its
   next batch starts: after the last object read, by its values in that
   order (the seek method), not after a number of objects. Each part of the
   order: [its key path from the object read (an array of keys),
   ascending]. */
@implementation ORMSeek : CPObject
{
    CPArray _order @accessors(readonly, getter=order);
    /* For each part of the order, whether its value can be nothing. */
    CPArray _nullable;
}

/* The sorts, then each part of the key no sort is by. No key, no seek. */
+ (ORMSeek)seekWithSorts:(CPArray)sorts key:(CPArray)key
{
    return [self seekWithSorts:sorts key:key entity:nil];
}

/* The same, knowing from the entity read which sorts can come to nothing,
   which "after" then reaches too. */
+ (ORMSeek)seekWithSorts:(CPArray)sorts key:(CPArray)key entity:(CPEntityDescription)entity
{
    if (!([key count] > 0))
        return nil;

    var order = (sorts || []).slice(),
        nullable = [];

    for (var i = 0; i < [sorts count]; i++)
        nullable.push(entity != nil && [self canBeNull:sorts[i][0] from:entity]);

    for (var k = 0; k < key.length; k++)
    {
        var sorted = NO;

        for (var i = 0; i < [sorts count]; i++)
            sorted = sorted || (sorts[i][0].length === 1 && sorts[i][0][0] === key[k]);

        if (!sorted)
        {
            order.push([[key[k]], YES]);
            nullable.push(NO);
        }
    }

    var seek = [[self alloc] init];

    seek._order = order;
    seek._nullable = nullable;

    return seek;
}

/* Whether the key path from an entity's object can come to nothing: an
   optional attribute, or one past an optional relationship. */
+ (BOOL)canBeNull:(CPArray)keys from:(CPEntityDescription)entity
{
    var at = entity;

    for (var i = 0; i < keys.length; i++)
    {
        var property = [[at propertiesByName] objectForKey:keys[i]];

        if (property == nil || [property isOptional])
            return YES;

        if ([property isKindOfClass:[CPRelationshipDescription class]])
        {
            if ([property isToMany])
                return YES;

            at = [property destinationEntity];
        }
    }

    return NO;
}

/* What comes after the values (the last object's, in the order, CPNull
   for nothing): each alternative a list of [key path, comparison ("=",
   "!=", ">" or "<"), value], all of which hold; "=" and "!=" CPNull for is
   and is not nothing. Nothing comes before any value, as Core Data and
   OData order it. nil when the values are not one for each part. */
- (CPArray)after:(CPArray)values
{
    if ([values count] !== _order.length)
        return nil;

    /* Nothing is less than any value, as Core Data's SQLite store and the
       OData spec have it (and FreeCoreData's stores): first ascending, last
       descending. (a > x) or (a = x and b > y) or ..., where for a part that
       can be nothing:
       - ascending after x: a > x; after nothing: a is something;
       - descending after x: a < x, or a is nothing; after nothing: none;
       - equal to nothing: a is nothing. */
    var alternatives = [];

    for (var i = 0; i < _order.length; i++)
    {
        var equal = [];

        for (var j = 0; j < i; j++)
            equal.push([_order[j][0], @"=", values[j]]);

        var path = _order[i][0],
            value = values[i],
            ascending = ORMPlanBool(_order[i][1]),
            nullable = i < _nullable.length && _nullable[i],
            strict = [];

        if (value === [CPNull null])
        {
            if (ascending)
                strict.push([path, @"!=", [CPNull null]]);
        }
        else
        {
            strict.push([path, ascending ? @">" : @"<", value]);

            if (!ascending && nullable)
                strict.push([path, @"=", [CPNull null]]);
        }

        for (var s = 0; s < strict.length; s++)
            alternatives.push(equal.concat([strict[s]]));
    }

    return alternatives;
}

/* "nr", "name, then nr": the order, to read. */
- (CPString)orderText
{
    var parts = [];

    for (var i = 0; i < _order.length; i++)
        parts.push(_order[i][0].join(".") + (ORMPlanBool(_order[i][1]) ? @"" : @" descending"));

    return parts.join(@", then ");
}

@end
