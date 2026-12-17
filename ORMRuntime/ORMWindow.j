/*
 * ORMWindow.j
 * ORMKit for Cappuccino
 *
 * Translated from ORMKit's ORMRuntime/ORMWindow.m.
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// One group's tuples for an aggregate over a window (ORMKit's
// docs/QUERIES.md, decorrelation): sorted by the window's column once,
// with the aggregate of every run of them from either end, so that "the
// tuples whose column is below this one's" is a binary search, not a pass
// over the group for each object asking.
//
// An order is a function(left, right) answering CPOrderedAscending,
// CPOrderedSame or CPOrderedDescending: a backend's (Core Data's values
// compare themselves; a service's JSON is compared as it is read).

@import <Foundation/Foundation.j>
@import "ORMQueryPlan.j"
@import "ORMTuple.j"

/* Values in their own order: -compare:, nothing before anything. */
function ORMWindowCompare(/* id */ left, /* id */ right)
{
    var none = left == nil || left === [CPNull null],
        other = right == nil || right === [CPNull null];

    if (none || other)
        return none === other ? CPOrderedSame : none ? CPOrderedAscending : CPOrderedDescending;

    return ORMPlanOrder(left, right);
}

@implementation ORMWindow : CPObject
{
    CPString _function;
    Function _order;
    /* The keys and values, sorted by key. */
    CPArray  _keys;
    CPArray  _values;
    /* For each i, how many values (and their sum) among the first i. */
    CPArray  _counts;
    CPArray  _sums;
    /* For max and min: for each level k and i, the index of the best value
       of the 2^k from i (CPNotFound for none). */
    CPArray  _best;
}

/* The better of two values' indices, for max or min. */
- (int)better:(int)left or:(int)right
{
    if (left === CPNotFound || right === CPNotFound)
        return left === CPNotFound ? right : left;

    var order = _order(_values[left], _values[right]),
        // CAPPUCCINO: the Objective-J compiler drops the parentheses of a
        // conditional that is another's condition, (a ? b : c) ? d : e,
        // and compiles a ? b : (c ? d : e). Hence the variable.
        keepsLeft = _function === @"max" ? order !== CPOrderedAscending : order !== CPOrderedDescending;

    return keepsLeft ? left : right;
}

/* The function ("count", "sum", "average", "max", "min") of the value
   column, over the tuples by the key column: those without a key left out,
   as no comparison holds of them. */
+ (ORMWindow)windowOf:(CPArray)tuples key:(int)keyColumn value:(int)valueColumn function:(CPString)aFunction order:(Function)order
{
    var window = [[self alloc] init],
        entries = [];

    window._function = aFunction;
    window._order = order;

    for (var i = 0; i < tuples.length; i++)
    {
        var tuple = tuples[i],
            count = [tuple count],
            key = keyColumn < count ? [tuple objectAtIndex:keyColumn] : [CPNull null],
            value = valueColumn < count ? [tuple objectAtIndex:valueColumn] : [CPNull null];

        if (key != nil && key !== [CPNull null])
            entries.push([key, value != nil ? value : [CPNull null]]);
    }

    entries.sort(function(left, right) { return order(left[0], right[0]); });

    var n = entries.length,
        keys = [],
        values = [];

    for (var i = 0; i < n; i++)
    {
        keys.push(entries[i][0]);
        values.push(entries[i][1]);
    }

    window._keys = keys;
    window._values = values;
    window._counts = [0];
    window._sums = [[CPDecimalNumber zero]];

    for (var i = 0; i < n; i++)
    {
        var value = values[i];

        window._counts.push(window._counts[i] + (value !== [CPNull null] ? 1 : 0));
        window._sums.push(ORMPlanIsNumeric(value) ? [window._sums[i] decimalNumberByAdding:ORMPlanDecimalOf(value)] : window._sums[i]);
    }

    if (aFunction === @"max" || aFunction === @"min")
    {
        var levels = 1;

        while ((1 << levels) <= n)
            levels++;

        window._best = [[]];

        for (var i = 0; i < n; i++)
            window._best[0].push(values[i] !== [CPNull null] ? i : CPNotFound);

        for (var k = 1; k < levels; k++)
        {
            var half = 1 << (k - 1),
                level = [];

            for (var i = 0; i + (1 << k) <= n; i++)
                level.push([window better:window._best[k - 1][i] or:window._best[k - 1][i + half]]);

            window._best.push(level);
        }
    }

    return window;
}

/* The first index whose key is not below the value (strictly: above it). */
- (int)boundOf:(id)value above:(BOOL)above
{
    var low = 0,
        high = _keys.length;

    while (low < high)
    {
        var middle = low + Math.floor((high - low) / 2),
            order = _order(_keys[middle], value);

        if (order === CPOrderedAscending || (above && order === CPOrderedSame))
            low = middle + 1;
        else
            high = middle;
    }

    return low;
}

/* The aggregate of the sorted entries from low up to high. */
- (id)aggregateFrom:(int)low to:(int)high
{
    if (high < low)
        high = low;

    var count = _counts[high] - _counts[low];

    if (_function === @"count")
        return count;

    var sum = [_sums[high] decimalNumberBySubtracting:_sums[low]];

    if (_function === @"sum")
        return sum;

    if (_function === @"average")
        return count > 0 ? [sum decimalNumberByDividingBy:[CPDecimalNumber decimalNumberWithString:String(count)]] : nil;

    if (_best == nil || high === low)
        return nil;

    var k = 0;

    while ((1 << (k + 1)) <= high - low)
        k++;

    var best = [self better:_best[k][low] or:_best[k][high - (1 << k)]];

    return best !== CPNotFound ? _values[best] : nil;
}

/* Where the entries a bound admits start (a lower bound) or end:
   [edge, lower]. */
- (CPArray)edgeOf:(CPString)comparison than:(id)value
{
    var lower = comparison.indexOf(">") === 0;

    if (comparison === @"<" || comparison === @">=")
        return [[self boundOf:value above:NO], lower];

    return [[self boundOf:value above:YES], lower];
}

/* The aggregate of the tuples whose key compares ("<", "<=", ">", ">=")
   with the value; a count or a sum of none is 0, the others nil. */
- (id)aggregateWhereKey:(CPString)comparison than:(id)value
{
    return [self aggregateWhereKey:comparison than:value and:nil than:nil];
}

/* The same between two bounds, each a comparison and a value ("> 1000"
   and "<= 2100"): the tuples whose key meets both. */
- (id)aggregateWhereKey:(CPString)comparison than:(id)value and:(CPString)other than:(id)otherValue
{
    var low = 0,
        high = _keys.length,
        bounds = [[comparison || @"", value != nil ? value : [CPNull null]]];

    if (other != nil)
        bounds.push([other, otherValue != nil ? otherValue : [CPNull null]]);

    for (var i = 0; i < bounds.length; i++)
    {
        /* No comparison holds: of none. */
        if ([@"<", @"<=", @">", @">="].indexOf(bounds[i][0]) === -1 || bounds[i][1] === [CPNull null])
            return [self aggregateFrom:0 to:0];

        var edge = [self edgeOf:bounds[i][0] than:bounds[i][1]];

        if (edge[1])
            low = MAX(low, edge[0]);
        else
            high = MIN(high, edge[0]);
    }

    return [self aggregateFrom:low to:high];
}

@end

/* A partition's window of the tuples; with other columns (their indexes),
   a dictionary of a window for each of their values, by their tuple's
   key. */
function ORMWindowsOf(/* CPArray */ tuples, /* int */ key, /* int */ value, /* CPArray */ also, /* CPString */ aFunction, /* Function */ order)
{
    if (!([also count] > 0))
        return [ORMWindow windowOf:tuples key:key value:value function:aFunction order:order];

    var parts = @{},
        tuplesOf = {};

    for (var i = 0; i < tuples.length; i++)
    {
        var tuple = tuples[i],
            values = [];

        for (var a = 0; a < also.length; a++)
            values.push(also[a] < [tuple count] ? [tuple objectAtIndex:also[a]] : [CPNull null]);

        var part = [ORMTuple tupleWithValues:values];

        if (tuplesOf[[part key]] === undefined)
            tuplesOf[[part key]] = [];

        tuplesOf[[part key]].push(tuple);
    }

    for (var partKey in tuplesOf)
        if (tuplesOf.hasOwnProperty(partKey))
            [parts setObject:[ORMWindow windowOf:tuplesOf[partKey] key:key value:value function:aFunction order:order] forKey:partKey];

    return parts;
}
