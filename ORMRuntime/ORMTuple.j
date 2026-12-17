/*
 * ORMTuple.j
 * ORMKit for Cappuccino
 *
 * Translated from ORMKit's ORMRuntime/ORMTuple.m.
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A row: its values, as the plan's columns list them, and a key of them
// made once. ORMKit's tuple is an NSArray with a hash that mixes its
// values'; here, where a dictionary's keys are strings, the key is a text
// of the values: equal values (1 and 1.0, a number and a decimal of the
// same value, two dates of the same moment) give the same text. Rows are
// made tuples where they are made, and kept as they are, in sets and maps
// too (by their keys); the rows a page gives are their values.

@import <Foundation/Foundation.j>

/* A value's part of a tuple's key: equal values, equal texts. */
function ORMTupleKeyOf(/* id */ value)
{
    if (value == nil || value === [CPNull null])
        return "~";

    if (typeof value === "string")
        return JSON.stringify(value);

    if (typeof value === "boolean")
        return value ? "#1" : "#0";

    if (typeof value === "number")
        return "#" + (Number.isInteger(value) && Math.abs(value) < 1e21 ? value.toFixed(0) : String(value));

    if (value instanceof Date)
        return "@" + value.getTime();

    if (Array.isArray(value))
    {
        var parts = [];

        for (var i = 0; i < value.length; i++)
            parts.push(ORMTupleKeyOf(value[i]));

        return "[" + parts.join(",") + "]";
    }

    if (value.isa && [value isKindOfClass:CPDecimalNumber])
        return "#" + [value stringValue];

    if (value.isa && [value isKindOfClass:ORMTuple])
        return [value key];

    if (value.isa && [value isKindOfClass:CPDictionary])
    {
        var keys = [[value allKeys] sortedArrayUsingSelector:@selector(compare:)],
            entries = [];

        for (var i = 0; i < keys.length; i++)
            entries.push(JSON.stringify(keys[i]) + ":" + ORMTupleKeyOf([value objectForKey:keys[i]]));

        return "{" + entries.join(",") + "}";
    }

    if (value.isa && [value respondsToSelector:@selector(UUIDString)])
        return "U" + [value UUIDString];

    /* An object compared by identity (a managed object): itself. */
    if (value.isa)
        return "&" + [value UID];

    /* An object of a service's JSON, which ORMKit has as a dictionary: by
       its members, null among them none. */
    if (typeof value === "object")
    {
        var names = Object.keys(value).sort(),
            members = [];

        for (var i = 0; i < names.length; i++)
            members.push(JSON.stringify(names[i]) + ":" + ORMTupleKeyOf(value[names[i]]));

        return "{" + members.join(",") + "}";
    }

    return "?" + String(value);
}

@implementation ORMTuple : CPObject
{
    CPArray  _values;
    CPString _key;
}

+ (ORMTuple)tupleWithValues:(CPArray)values
{
    if (values != nil && values.isa && [values isKindOfClass:ORMTuple])
        return values;

    var tuple = [[self alloc] init];

    tuple._values = values != nil ? values.slice() : [];
    tuple._key = ORMTupleKeyOf(tuple._values);

    return tuple;
}

- (int)count
{
    return _values.length;
}

- (id)objectAtIndex:(int)index
{
    return _values[index];
}

/* Its values, as the plain array an app is given. */
- (CPArray)values
{
    return _values;
}

/* What a map of tuples is keyed by: equal tuples, equal keys. */
- (CPString)key
{
    return _key;
}

- (unsigned)hash
{
    return _key;
}

- (BOOL)isEqual:(id)other
{
    return other === self || (other != nil && other.isa && [other isKindOfClass:ORMTuple] && other._key === _key);
}

- (id)copy
{
    return self;
}

- (CPString)description
{
    var said = [];

    for (var i = 0; i < _values.length; i++)
        said.push(_values[i] == nil ? "(null)" : _values[i].isa ? [_values[i] description] : String(_values[i]));

    return "(" + said.join(", ") + ")";
}

@end
