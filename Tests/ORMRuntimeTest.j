/*
 * ORMRuntimeTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// The framework is imported whole by its umbrella, and what its tables are
// read with, XML property lists, is read as ORMKit writes them.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMRuntime.j>

@implementation ORMRuntimeTest : OJTestCase

- (void)testTheUmbrellaHasEveryClass
{
    var names = [@"ORMQueryPlan", @"ORMTables", @"ORMValidator", @"ORMForm", @"ORMFormElement", @"ORMFormSession",
                 @"ORMFlowSession", @"ORMFlowStep", @"ORMFlowWay"];

    for (var i = 0; i < names.length; i++)
        [self assertNotNull:CPClassFromString(names[i]) message:names[i]];

    [self assert:1 equals:ORMFormFormat];
    [self assert:1 equals:ORMTablesFormat];
}

- (void)testAnXMLPropertyListIsRead
{
    var text = '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0">\n<dict>\n\t<key>format</key>\n\t<integer>1</integer>\n\t<key>elements</key>\n\t<array>\n\t\t<dict><key>name</key><string>a &amp; b</string><key>written</key><true/></dict>\n\t</array>\n</dict>\n</plist>\n',
        list = [CPPropertyListSerialization propertyListFromData:[CPData dataWithRawString:text] format:CPPropertyListXMLFormat_v1_0];

    [self assert:1 equals:[list objectForKey:@"format"]];
    [self assert:@"a & b" equals:[[[list objectForKey:@"elements"] objectAtIndex:0] objectForKey:@"name"]];
    [self assertTrue:[[[list objectForKey:@"elements"] objectAtIndex:0] objectForKey:@"written"]];
}

@end
