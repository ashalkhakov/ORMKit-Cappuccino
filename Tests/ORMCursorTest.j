/*
 * ORMCursorTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A plan's cursors: filtering, bound joins, pages with no tuple twice, a
// union's pages, and the seek order a scan reads in. The page reader's
// tests are ORMKit's (ORMKitTests/ORMQueryTests.m); the rest say what
// ORMCursor.h promises, each with an input that answers at once and one
// that answers later.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMCursor.j>

/* Batches given beforehand, one a call; later, each answered when asked
   to (-answer). */
@implementation ORMTestBatches : CPObject
{
    CPArray _batches @accessors(property=batches);
    BOOL    _later   @accessors(property=later);
    CPArray _waiting;
}

- (BOOL)atEnd
{
    return _batches.length === 0;
}

- (void)next:(int)count completion:(Function)completion
{
    var objects = _batches.length > 0 ? _batches.shift() : [],
        batch = [ORMBatch batchWithObjects:objects answers:@{}];

    if (!_later)
        return completion(batch, nil);

    if (_waiting == nil)
        _waiting = [];

    _waiting.push(function() { completion(batch, nil); });
}

/* The answers asked for so far; how many there were. */
- (int)answer
{
    var waiting = _waiting || [];

    _waiting = [];

    for (var i = 0; i < waiting.length; i++)
        waiting[i]();

    return waiting.length;
}

@end

/* Rows given beforehand, by object; it keeps those not in leftOut. */
@implementation ORMTestRows : CPObject
{
    CPDictionary _answers @accessors(property=answers);
    Object       _rows    @accessors(property=rows);
    CPArray      _leftOut @accessors(property=leftOut);
    CPArray      _answersSeen;
}

- (BOOL)keeps:(id)object
{
    if (_answersSeen == nil)
        _answersSeen = [];

    _answersSeen.push(_answers);

    return (_leftOut || []).indexOf(object) === -1;
}

- (CPArray)answersSeen
{
    return _answersSeen;
}

- (CPArray)rowsOf:(id)object
{
    var rows = _rows[object] || [],
        tuples = [];

    for (var i = 0; i < rows.length; i++)
        tuples.push([ORMTuple tupleWithValues:rows[i]]);

    return tuples;
}

@end

/* A page source of pages given beforehand, each [objects, rows]. */
@implementation ORMTestPages : CPObject
{
    CPArray _pages @accessors(property=pages);
    int     _asked @accessors(getter=asked);
}

+ (ORMTestPages)pages:(CPArray)pages
{
    var source = [[self alloc] init];

    source._pages = pages;
    source._asked = 0;

    return source;
}

- (BOOL)atEnd
{
    return _pages.length === 0;
}

- (void)nextPage:(int)size completion:(Function)completion
{
    var page = _pages.length > 0 ? _pages.shift() : [[], []];

    _asked++;
    completion([ORMQueryResult resultWithObjects:page[0] columnTitles:[@"X", @"N"] rows:page[1]], nil);
}

@end

@implementation ORMCursorTest : OJTestCase
{
    ORMQueryResult _page;
    CPError        _error;
    int            _answers;
}

- (void)setUp
{
    _page = nil;
    _error = nil;
    _answers = 0;
}

- (ORMTestBatches)batches:(CPArray)batches
{
    var cursor = [[ORMTestBatches alloc] init];

    [cursor setBatches:batches];

    return cursor;
}

- (ORMTestRows)rows:(Object)rows
{
    var evaluator = [[ORMTestRows alloc] init];

    [evaluator setRows:rows];

    return evaluator;
}

/* The page a source gives, kept. */
- (void)pageOf:(id)source size:(int)size
{
    _page = nil;
    [source nextPage:size completion:function(page, error)
    {
        _answers++;
        _page = page;
        _error = error;
    }];
}

/* Every row a source gives, a page at a time. */
- (CPArray)allRowsOf:(id)source size:(int)size
{
    var rows = [],
        pages = 0;

    while (![source atEnd] && pages++ < 100)
    {
        [self pageOf:source size:size];
        [self assertNotNull:_page message:[_error description]];
        [rows addObjectsFromArray:[_page rows]];
    }

    return rows;
}

#pragma mark ORMKit's

/* No tuple twice: where the rows list the object read, an object's rows
   are compared with its own only, and nothing is kept between objects;
   else every row given is. */
- (void)testRowsOfObjectsApartAreNotKept
{
    var rows = { "a": [[@"a", 1], [@"a", 1], [@"a", 2]], "b": [[@"b", 1]] },
        apart = [YES, NO];

    for (var i = 0; i < apart.length; i++)
    {
        var reader = [[ORMPageReader alloc] initWithInput:[self batches:[[@"a"], [@"b"]]] evaluator:[self rows:rows] columnTitles:[@"X", @"N"]];

        [reader setObjectsApart:apart[i]];
        [self pageOf:reader size:10];
        [self assert:[@"a", @"b"] equals:[_page objects]];
        [self assert:[[@"a", 1], [@"a", 2], [@"b", 1]] equals:[_page rows]];
        [self assert:apart[i] ? 0 : 3 equals:[reader rowsKept]];
    }
}

/* Rows in their own order: equal ones of objects one after another, so
   only the last object's are kept. */
- (void)testRowsInOrderKeepOnlyTheLast
{
    var evaluator = [self rows:{ "a": [[@"x"], [@"x"]], "b": [[@"x"]], "c": [[@"y"]], "d": [[@"y"]] }],
        reader = [[ORMPageReader alloc] initWithInput:[self batches:[[@"a", @"b"], [@"c", @"d"]]] evaluator:evaluator columnTitles:[@"X"]],
        rows = [];

    [reader setRowsInOrder:YES];

    while (![reader atEnd])
    {
        [self pageOf:reader size:2];
        [rows addObjectsFromArray:[_page rows]];
        [self assertTrue:[reader rowsKept] <= 1];
    }

    [self assert:[[@"x"], [@"y"]] equals:rows];
}

#pragma mark Pages

/* A page answered later is the same page: filled from the input's
   completions as they come. */
- (void)testAPageIsFilledFromAnswersThatComeLater
{
    var input = [self batches:[[@"a"], [@"b"], [@"c"]]],
        reader = [[ORMPageReader alloc] initWithInput:input evaluator:[self rows:{ "a": [[1]], "b": [[2]], "c": [[1]] }] columnTitles:[@"N"]];

    [input setLater:YES];
    [self pageOf:reader size:2];
    [self assertNull:_page];
    [self assert:1 equals:[input answer]];
    [self assertNull:_page];
    [self assert:1 equals:[input answer]];
    [self assert:[@"a", @"b"] equals:[_page objects]];
    [self assert:[[1], [2]] equals:[_page rows]];
    [self assert:1 equals:_answers];

    [self pageOf:reader size:2];
    [self assert:1 equals:[input answer]];
    [self assert:[@"c"] equals:[_page objects]];
    [self assert:[] equals:[_page rows]];
    [self assertTrue:[reader atEnd]];
}

/* Sorted: the whole input read first, then pages of its rows in order,
   each with its rows' objects; a missing value first, descending columns
   the other way. */
- (void)testSortedPagesAreOfAllTheRows
{
    var rows = { "a": [[2, @"x"], [[CPNull null], @"y"]], "b": [[1, @"z"], [2, @"w"]], "c": [[1, @"a"]] },
        reader = [[ORMPageReader alloc] initWithInput:[self batches:[[@"a"], [@"b", @"c"]]] evaluator:[self rows:rows] columnTitles:[@"N", @"S"]];

    [reader setSortColumns:[[0, YES], [1, NO]]];
    [self pageOf:reader size:3];
    [self assert:[[[CPNull null], @"y"], [1, @"z"], [1, @"a"]] equals:[_page rows]];
    [self assert:[@"a", @"b", @"c"] equals:[_page objects]];
    [self assertFalse:[reader atEnd]];
    [self pageOf:reader size:3];
    [self assert:[[2, @"x"], [2, @"w"]] equals:[_page rows]];
    [self assert:[@"a", @"b"] equals:[_page objects]];
    [self assertTrue:[reader atEnd]];
}

/* Rows compare a missing value first, numbers by value whatever their
   kind, values of other kinds by their descriptions. */
- (void)testRowsCompareByKind
{
    var columns = [[0, YES]],
        decimal = [CPDecimalNumber decimalNumberWithString:@"1.5"];

    [self assert:CPOrderedAscending equals:ORMCompareRowsBy([[CPNull null]], [0], columns)];
    [self assert:CPOrderedSame equals:ORMCompareRowsBy([1.5], [decimal], columns)];
    [self assert:CPOrderedAscending equals:ORMCompareRowsBy([decimal], [2], columns)];
    [self assert:CPOrderedDescending equals:ORMCompareRowsBy([10], [9], columns)];
    [self assert:CPOrderedAscending equals:ORMCompareRowsBy([new Date(0)], [new Date(1)], columns)];
    [self assert:CPOrderedAscending equals:ORMCompareRowsBy([10], [@"9"], columns)];
    [self assert:CPOrderedDescending equals:ORMCompareRowsBy([1], [2], [[0, NO]])];
}

#pragma mark Filter and bound joins

/* A filter keeps what the evaluator keeps, its answers set to the batch's
   while it asks. */
- (void)testAFilterKeepsWhatTheEvaluatorKeeps
{
    var evaluator = [self rows:{}],
        input = [self batches:[[@"a", @"b", @"c"]]],
        joined = [[ORMBindJoinCursor alloc] initWithInput:input name:@"bag" scope:nil read:function(values, done) { done(@"all", nil); }],
        filter = [[ORMFilterCursor alloc] initWithInput:joined evaluator:evaluator],
        error = nil;

    [evaluator setLeftOut:[@"b"]];

    var batch = [ORMBatch batchNowFrom:filter count:3 error:@ref(error)];

    [self assert:[@"a", @"c"] equals:[batch objects]];
    [self assert:@"all" equals:[[batch answers] objectForKey:@"bag"]];
    [self assert:@"all" equals:[[evaluator answersSeen][0] objectForKey:@"bag"]];
    [self assertNull:[evaluator answers]];
    [self assertTrue:[filter atEnd]];
}

/* A join with a scope reads for each batch's values; without one, once
   for all; and not for an empty batch. */
- (void)testABoundJoinReadsForEachBatchOrOnce
{
    var asked = [],
        read = function(values, done) { asked.push(values); done(asked.length, nil); },
        scope = function(batch) { return [batch objects]; },
        scoped = [[ORMBindJoinCursor alloc] initWithInput:[self batches:[[@"a"], [], [@"b", @"c"]]] name:@"j" scope:scope read:read],
        error = nil;

    [self assert:1 equals:[[[ORMBatch batchNowFrom:scoped count:5 error:@ref(error)] answers] objectForKey:@"j"]];
    [self assert:[] equals:[[ORMBatch batchNowFrom:scoped count:5 error:@ref(error)] objects]];
    [self assert:2 equals:[[[ORMBatch batchNowFrom:scoped count:5 error:@ref(error)] answers] objectForKey:@"j"]];
    [self assert:[[@"a"], [@"b", @"c"]] equals:asked];

    asked = [];

    var whole = [[ORMBindJoinCursor alloc] initWithInput:[self batches:[[@"a"], [@"b"]]] name:@"j" scope:nil read:read];

    [ORMBatch batchNowFrom:whole count:5 error:@ref(error)];
    [self assert:1 equals:[[[ORMBatch batchNowFrom:whole count:5 error:@ref(error)] answers] objectForKey:@"j"]];
    [self assert:1 equals:asked.length];
}

/* A read that fails fails the batch; a cursor that answers later is no
   batch now, and says so. */
- (void)testFailuresAndLateAnswersAreSaid
{
    var failing = [[ORMBindJoinCursor alloc] initWithInput:[self batches:[[@"a"]]] name:@"j" scope:nil
                                                       read:function(values, done) { done(nil, [CPError errorWithDomain:ORMQueryPlanErrorDomain code:3 userInfo:@{ CPLocalizedDescriptionKey: @"no service" }]); }],
        error = nil;

    [self assertNull:[ORMBatch batchNowFrom:failing count:1 error:@ref(error)]];
    [self assert:@"no service" equals:[error localizedDescription]];

    var later = [self batches:[[@"a"]]];

    [later setLater:YES];
    error = nil;
    [self assertNull:[ORMBatch batchNowFrom:later count:1 error:@ref(error)]];
    [self assert:@"A cursor that should answer at once did not." equals:[error localizedDescription]];
}

#pragma mark A union

/* Not sorted: a variant's rows after another's, none twice, a page of no
   rows passed over. */
- (void)testAUnionGivesEachRowOnce
{
    var first = [ORMTestPages pages:[[[@"a"], [[1, @"x"], [2, @"y"]]]]],
        second = [ORMTestPages pages:[[[@"b"], [[2, @"y"]]], [[@"c"], [[3, @"z"]]]]],
        union = [[ORMUnionReader alloc] initWithVariants:[first, second] columnTitles:[@"N", @"S"] sortColumns:[] outerColumns:nil];

    [self pageOf:union size:5];
    [self assert:[[1, @"x"], [2, @"y"]] equals:[_page rows]];
    [self pageOf:union size:5];
    [self assert:[@"b"] equals:[_page objects]];
    [self assert:[] equals:[_page rows]];
    [self pageOf:union size:5];
    [self assert:[[3, @"z"]] equals:[_page rows]];
    [self assertTrue:[union atEnd]];
}

/* Sorted: the variants' rows merged in the union's order. */
- (void)testASortedUnionMergesItsVariants
{
    var first = [ORMTestPages pages:[[[@"a"], [[1, @"x"], [4, @"x"]]], [[@"d"], [[6, @"x"]]]]],
        second = [ORMTestPages pages:[[[@"b"], [[2, @"y"], [4, @"x"]]], [[@"c"], [[5, @"y"]]]]],
        union = [[ORMUnionReader alloc] initWithVariants:[first, second] columnTitles:[@"N", @"S"] sortColumns:[[0, YES]] outerColumns:nil];

    [self assert:[[1, @"x"], [2, @"y"], [4, @"x"], [5, @"y"], [6, @"x"]] equals:[self allRowsOf:union size:2]];
}

/* Under a maybe: a row with none at the outer columns given only where no
   variant finds some for the others, at the end; sorted, among the rest. */
- (void)testAMaybesEmptyRowsComeOnlyWhereNothingElseDoes
{
    var none = [CPNull null],
        outer = [CPIndexSet indexSetWithIndex:1],
        pages = function()
        {
            return [[ORMTestPages pages:[[[@"a"], [[1, none], [2, none]]]]], [ORMTestPages pages:[[[@"b"], [[2, @"y"], [3, @"z"]]]]]];
        },
        union = [[ORMUnionReader alloc] initWithVariants:pages() columnTitles:[@"N", @"S"] sortColumns:[] outerColumns:outer];

    [self assert:[[2, @"y"], [3, @"z"], [1, none]] equals:[self allRowsOf:union size:5]];

    var sorted = [[ORMUnionReader alloc] initWithVariants:pages() columnTitles:[@"N", @"S"] sortColumns:[[0, YES]] outerColumns:outer];

    [self assert:[[1, none], [2, @"y"], [3, @"z"]] equals:[self allRowsOf:sorted size:2]];
    [self assert:[[1, none], [2, @"y"]] equals:ORMOuterRows([[1, none], [2, none], [2, @"y"]], outer)];
}

#pragma mark Seeking

/* The order made total by the key, and what comes after a last object:
   nothing before any value, a descending part that can be nothing
   reaching it. */
- (void)testASeekReadsOnAfterTheLastObject
{
    var seek = [ORMSeek seekWithSorts:[[[@"name"], YES], [[@"nr"], NO]] key:[@"nr", @"site"]],
        none = [CPNull null];

    [self assert:@"name, then nr descending, then site" equals:[seek orderText]];
    [self assertNull:[seek after:[@"x"]]];
    [self assert:[[[[@"name"], @">", @"Bo"]],
                  [[[@"name"], @"=", @"Bo"], [[@"nr"], @"<", 7]],
                  [[[@"name"], @"=", @"Bo"], [[@"nr"], @"=", 7], [[@"site"], @">", @"s1"]]]
          equals:[seek after:[@"Bo", 7, @"s1"]]];
    [self assert:[[[[@"name"], @"!=", none]],
                  [[[@"name"], @"=", none], [[@"nr"], @"<", 7]],
                  [[[@"name"], @"=", none], [[@"nr"], @"=", 7], [[@"site"], @">", @"s1"]]]
          equals:[seek after:[none, 7, @"s1"]]];
    [self assertNull:[ORMSeek seekWithSorts:[] key:[]]];
}

/* Which sorts can come to nothing, from the entity: then a descending one
   reaches nothing after a value. */
- (void)testASeekKnowsWhatCanBeNothing
{
    var model = [[CPManagedObjectModel alloc] init],
        site = [[CPEntityDescription alloc] init],
        machine = [[CPEntityDescription alloc] init],
        name = [[CPAttributeDescription alloc] init],
        nr = [[CPAttributeDescription alloc] init],
        at = [[CPRelationshipDescription alloc] init];

    [site setName:@"Site"];
    [machine setName:@"Machine"];
    [name setName:@"name"];
    [name setAttributeType:CPStringAttributeType];
    [nr setName:@"nr"];
    [nr setAttributeType:CPInteger64AttributeType];
    [nr setOptional:NO];
    [at setName:@"site"];
    [at setDestinationEntity:site];
    [at setMaxCount:1];
    [at setOptional:NO];
    [site setProperties:[name]];
    [machine setProperties:[nr, at]];
    [model setEntities:[site, machine]];

    [self assertFalse:[ORMSeek canBeNull:[@"nr"] from:machine]];
    [self assertTrue:[ORMSeek canBeNull:[@"site", @"name"] from:machine]];
    [self assertTrue:[ORMSeek canBeNull:[@"gone"] from:machine]];

    var seek = [ORMSeek seekWithSorts:[[[@"site", @"name"], NO]] key:[@"nr"] entity:machine];

    [self assert:[[[[@"site", @"name"], @"<", @"x"]], [[[@"site", @"name"], @"=", [CPNull null]]],
                  [[[@"site", @"name"], @"=", @"x"], [[@"nr"], @">", 3]]]
          equals:[seek after:[@"x", 3]]];
}

@end
