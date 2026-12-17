/*
 * ORMFixtures.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// The fixtures (Scripts/fixtures.sh) and the oracle's answers of them
// (Scripts/oracle.sh), read as property lists.

@import <Foundation/Foundation.j>

/* The property list in Tests/Fixtures at the path. */
function ORMFixtureList(/* CPString */ path)
{
    var text = process.mainModule.require("fs").readFileSync(process.cwd() + @"/Tests/Fixtures/" + path, "utf8");

    return [CPPropertyListSerialization propertyListFromData:[CPData dataWithRawString:text] format:CPPropertyListXMLFormat_v1_0];
}

/* What is at the keys and indexes in a property list. */
function ORMFixtureAt(/* id */ list, /* CPArray */ path)
{
    for (var i = 0; i < [path count] && list != nil; i++)
        list = typeof path[i] === "number" ? list[path[i]] : [list objectForKey:path[i]];

    return list;
}
