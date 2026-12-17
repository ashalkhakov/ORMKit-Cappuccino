/*
 * ORMFormValuesTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A form's texts read as values, and values written as texts, as ORMKit's
// do (Tests/Fixtures/FormValues.cases and .expected, Scripts/oracle.m).

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMFormValues.j>
@import "ORMFixtures.j"

var ORMTestAttributeTypes = { "Integer 64": CPInteger64AttributeType, "Decimal": CPDecimalAttributeType, "Double": CPDoubleAttributeType,
                              "Boolean": CPBooleanAttributeType, "UUID": CPUUIDAttributeType, "Date": CPDateAttributeType,
                              "String": CPStringAttributeType };

@implementation ORMFormValuesTest : OJTestCase

/* A value as the oracle's property list says it. */
- (id)said:(id)value
{
    if (value != nil && value.isa && [value isKindOfClass:[CPDecimalNumber class]])
        return [value stringValue];

    if (value != nil && value.isa && [value isKindOfClass:[CPDate class]])
        return value.getTime() / 1000;

    if (value != nil && value.isa && [value isKindOfClass:[CPUUID class]])
        return [value UUIDString];

    return value;
}

/* A case's value as a value of its kind. */
- (id)valueOf:(CPDictionary)given
{
    var kind = [given objectForKey:@"kind"],
        value = [given objectForKey:@"value"];

    if (kind === @"decimal")
        return [CPDecimalNumber decimalNumberWithString:value];

    if (kind === @"uuid")
        return [[CPUUID alloc] initWithUUIDString:value];

    if (kind === @"null")
        return [CPNull null];

    return value;
}

- (void)testTextsAreReadAsORMKitReadsThem
{
    var cases = [ORMFixtureList(@"FormValues.cases") objectForKey:@"values"],
        expected = [ORMFixtureList(@"FormValues.expected") objectForKey:@"values"],
        mismatches = [];

    for (var i = 0; i < cases.length; i++)
    {
        /* What ORMKit answers differently on Apple and GNUstep, by a bug of
           one of them (the case says which): not compared until it is
           fixed. */
        if ([cases[i] objectForKey:@"unsettled"] != nil)
            continue;

        var attribute = [[CPAttributeDescription alloc] init],
            problem = nil;

        [attribute setAttributeType:ORMTestAttributeTypes[[cases[i] objectForKey:@"type"]]];

        var value = [self said:ORMFormValue([cases[i] objectForKey:@"text"], attribute, @ref(problem))],
            wanted = expected[i],
            wantedValue = [wanted objectForKey:@"value"];

        if (!(value === wantedValue || (value != nil && wantedValue != nil && Number(value) === Number(wantedValue) && typeof value === typeof wantedValue))
            || problem != [wanted objectForKey:@"problem"])
            mismatches.push([cases[i] objectForKey:@"type"] + @" '" + [cases[i] objectForKey:@"text"] + @"': expected "
                + ORMPlanSaid(wantedValue) + @"/" + ORMPlanSaid([wanted objectForKey:@"problem"]) + @" but was "
                + ORMPlanSaid(value) + @"/" + ORMPlanSaid(problem));
    }

    [self assert:@"" equals:mismatches.join(@"\n")];
}

- (void)testValuesAreWrittenAsORMKitWritesThem
{
    var cases = [ORMFixtureList(@"FormValues.cases") objectForKey:@"texts"],
        expected = [ORMFixtureList(@"FormValues.expected") objectForKey:@"texts"],
        mismatches = [];

    for (var i = 0; i < cases.length; i++)
    {
        var text = ORMFormText([self valueOf:cases[i]], [cases[i] objectForKey:@"type"], nil);

        if (text !== expected[i])
            mismatches.push(ORMPlanSaid([cases[i] objectForKey:@"value"]) + @" as " + [cases[i] objectForKey:@"type"] + @": expected '"
                + expected[i] + @"' but was '" + text + @"'");
    }

    [self assert:@"" equals:mismatches.join(@"\n")];
}

/* A set of choices' keys: in order, space separated, each once. */
- (void)testKeysAreSpaceSeparatedInOrder
{
    [self assert:@"a b c" equals:ORMFormKeysText([@"c", @"a", @"b"])];
    [self assert:[@"a", @"b", @"c"] equals:ORMFormKeysOf(@" c  a\nb a ")];
    [self assert:[] equals:ORMFormKeysOf(@"")];
}

@end
