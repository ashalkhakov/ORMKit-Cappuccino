/*
 * ORMQueryInterpreter.j
 * ORMKit for Cappuccino
 *
 * Translated from ORMKit's ORMRuntime/ORMQueryInterpreter.m.
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// What a plan read, or a page of it. ORMKit's interpreter, which runs a
// plan against the app's own Core Data store, is not here: an app in the
// browser reads its plans from the service (ORMQueryOData).
// LATER: ORMQueryInterpreter and ORMQueryCursor, should an app run a plan
// against its own context.

@import <Foundation/Foundation.j>

/* What a plan read, or a page of it: the objects, and the rows they make,
   a result set: a tuple for each way an object meets the plan's conditions
   (each member a some binds, each alternative of an or), a value per
   column, each value of a column a maybe reaches (or CPNull, none), and no
   tuple twice, across pages too. */
@implementation ORMQueryResult : CPObject
{
    CPArray _objects      @accessors(readonly, getter=objects);
    CPArray _columnTitles @accessors(readonly, getter=columnTitles);
    CPArray _rows         @accessors(readonly, getter=rows);
}

+ (ORMQueryResult)resultWithObjects:(CPArray)objects columnTitles:(CPArray)titles rows:(CPArray)rows
{
    var result = [[self alloc] init];

    result._objects = [objects copy] || [];
    result._columnTitles = [titles copy] || [];
    result._rows = [rows copy] || [];

    return result;
}

@end
