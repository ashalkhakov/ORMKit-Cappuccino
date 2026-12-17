/*
 * ORMTupleTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// Tuples are equal as ORMKit's are, by -isEqualToArray: of their values:
// a number and a decimal of the same value, the same moment, nil and
// CPNull; and only those.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMTuple.j>

@implementation ORMTupleTest : OJTestCase

- (ORMTuple)tuple:(CPArray)values
{
    return [ORMTuple tupleWithValues:values];
}

- (void)testEqualValuesMakeEqualTuples
{
    var same = [
        [[1, @"a"], [1.0, @"a"]],
        [[1.5], [[CPDecimalNumber decimalNumberWithString:@"1.50"]]],
        [[0.1], [[CPDecimalNumber decimalNumberWithString:@"0.1"]]],
        [[new Date(1794268800000)], [new Date(1794268800000)]],
        [[nil, 2], [[CPNull null], 2]],
        [[YES], [1]],
        [[[1, 2]], [[1, 2]]],
        [[@{ @"b": 1, @"a": 2 }], [@{ @"a": 2, @"b": 1 }]],
        [[{ "Id": 3, "Site": { "Code": "N" }, "Note": null }], [{ "Note": null, "Site": { "Code": "N" }, "Id": 3.0 }]]
    ];

    for (var i = 0; i < same.length; i++)
    {
        var left = [self tuple:same[i][0]],
            right = [self tuple:same[i][1]];

        [self assertTrue:[left isEqual:right] message:[left description] + " and " + [right description]];
        [self assert:[left hash] equals:[right hash]];
    }
}

- (void)testOtherValuesMakeOtherTuples
{
    var other = [
        [[1], [@"1"]],
        [[1], [2]],
        [[1, 2], [2, 1]],
        [[1], [1, nil]],
        [[@""], [nil]],
        [[new Date(0)], [0]],
        [[[CPDecimalNumber decimalNumberWithString:@"1.25"]], [1.2]],
        [[@"a,b"], [@"a", @"b"]],
        [[[CPObject new]], [[CPObject new]]],
        [[{ "Id": 3 }], [{ "Id": 4 }]],
        [[{ "Id": 3 }], [{ "Id": 3, "Note": "x" }]]
    ];

    for (var i = 0; i < other.length; i++)
    {
        var left = [self tuple:other[i][0]],
            right = [self tuple:other[i][1]];

        [self assertFalse:[left isEqual:right] message:[left description] + " and " + [right description]];
    }
}

- (void)testATupleIsItsOwnTuple
{
    var tuple = [self tuple:[1, @"x"]];

    [self assert:tuple same:[ORMTuple tupleWithValues:tuple]];
    [self assert:2 equals:[tuple count]];
    [self assert:@"x" equals:[tuple objectAtIndex:1]];
}

@end
