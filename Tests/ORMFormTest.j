/*
 * ORMFormTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// Every form's contract answers what ORMKit's does (Tests/Fixtures/
// Forms.expected, Scripts/oracle.m's ORMFormOracle): the same values, rows
// and errors are made of each form here as there.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMForm.j>
@import "ORMFixtures.j"

/* A property list holds no nil: "(nil)" says none. */
var ORMTestOrNil = function(value)
{
    return value != nil ? value : @"(nil)";
};

@implementation ORMFormTest : OJTestCase

- (CPString)textOf:(ORMQueryPlan)plan error:(CPError)error
{
    return plan != nil ? [plan text] : @"error: " + (error != nil ? [error localizedDescription] : @"none");
}

- (CPDictionary)elementOf:(ORMFormElement)element
{
    var labels = [],
        items = [element items] || [];

    for (var i = 0; i < items.length; i++)
        labels.push([element labelOfItem:items[i]]);

    return @{ @"name": [element name], @"kind": [element kind], @"schemaType": [element schemaType],
              @"column": [element column] === CPNotFound ? -1 : [element column],
              @"part": [element part] === CPNotFound ? -1 : [element part],
              @"entityName": ORMTestOrNil([element entityName]), @"keyName": ORMTestOrNil([element keyName]),
              @"written": [element written], @"many": [element many], @"role": [element role], @"given": [element given],
              @"label": [element label], @"hint": ORMTestOrNil([element hint]), @"required": [element required],
              @"items": ORMTestOrNil([element items]), @"itemLabels": ORMTestOrNil([element itemLabels]), @"labelsOfItems": labels,
              @"labelOfNone": ORMTestOrNil([element labelOfItem:@"none-such"]), @"path": ORMTestOrNil([element path]),
              @"group": ORMTestOrNil([element group]), @"subtype": ORMTestOrNil([element subtype]),
              @"identifies": ORMTestOrNil([element identifies]), @"aggregate": ORMTestOrNil([element aggregate]),
              @"read": [element read] != nil ? [[element read] text] : @"(nil)", @"readColumn": [element readColumn] };
}

/* Every element given a value: "7". */
- (CPDictionary)sevensOf:(ORMForm)form
{
    var values = @{};

    for (var i = 0; i < [[form elements] count]; i++)
        [values setObject:@"7" forKey:[[form elements][i] name]];

    return values;
}

/* The instance given nothing, each repeat three rows: each element of a
   row "1.5", "2" and "abc" in turn. */
- (CPDictionary)rowsInstanceOf:(ORMForm)form
{
    var instance = [CPMutableDictionary dictionaryWithDictionary:[form instanceGiven:@{}]],
        names = [form repeatNames];

    for (var n = 0; n < names.length; n++)
    {
        var rows = [],
            texts = [@"1.5", @"2", @"abc"],
            elements = [[form repeatNamed:names[n]] elements];

        for (var t = 0; t < texts.length; t++)
        {
            var row = @{};

            for (var e = 0; e < elements.length; e++)
                [row setObject:texts[t] forKey:[elements[e] name]];

            rows.push(row);
        }

        [instance setObject:rows forKey:names[n]];
    }

    return instance;
}

/* Rows of each element read on its own: two, of three columns. */
- (CPDictionary)ownRowsOf:(ORMForm)form
{
    var rows = @{};

    for (var i = 0; i < [[form elements] count]; i++)
        if ([[form elements][i] read] != nil)
            [rows setObject:[[@"b", @"k2", 12], [@"a", @"k1", @"k1"]] forKey:[[form elements][i] name]];

    return rows;
}

- (CPError)error:(int)code info:(CPDictionary)info
{
    return [CPError errorWithDomain:CPCocoaErrorDomain code:code userInfo:info];
}

/* Errors of a refused save, made of the form's elements, as the oracle's
   are. */
- (CPArray)errorsOf:(ORMForm)form
{
    var elements = [form elements],
        errors = [],
        keys = elements.length > 1 ? [[elements[0] name], [elements[1] name]] : [],
        rule = [[[[form messages] allKeys] || [] sortedArrayUsingSelector:@selector(compare:)] firstObject] || @"C2";

    errors.push([self error:CPManagedObjectValidationError
                       info:@{ CPLocalizedDescriptionKey: @"Rule one.", @"ORMConstraint": @"C1", @"ORMKeys": keys }]);
    errors.push([self error:CPManagedObjectValidationError
                       info:@{ CPLocalizedDescriptionKey: @"Rule two.", @"ORMConstraint": rule, @"ORMKeys": [],
                               CPValidationKeyErrorKey: [form keyElement] || @"" }]);

    for (var i = 0; i < elements.length; i++)
    {
        if ([elements[i] role] === @"entered")
        {
            errors.push([self error:CPValidationMissingMandatoryPropertyError
                               info:@{ CPLocalizedDescriptionKey: @"It is missing.", CPValidationKeyErrorKey: [elements[i] name] }]);
            break;
        }
    }

    for (var i = 0; i < elements.length; i++)
    {
        if ([elements[i] role] === @"given")
        {
            errors.push([self error:CPManagedObjectValidationError
                               info:@{ CPLocalizedDescriptionKey: @"Rule four.", CPValidationKeyErrorKey: [elements[i] name] }]);
            break;
        }
    }

    return errors;
}

/* What a refused save's errors say by element, the form's own under
   "(form)": Cappuccino's property list reader takes an empty key for
   false. */
- (CPDictionary)errorsSaidOf:(CPDictionary)errors
{
    var said = [CPMutableDictionary dictionaryWithDictionary:errors];

    if ([said objectForKey:@""] != nil)
    {
        [said setObject:[said objectForKey:@""] forKey:@"(form)"];
        [said removeObjectForKey:@""];
    }

    return said;
}

- (CPDictionary)answersOf:(ORMForm)form row:(CPArray)row
{
    var answers = @{},
        elements = [];

    for (var i = 0; i < [[form elements] count]; i++)
        elements.push([self elementOf:[form elements][i]]);

    [answers setObject:elements forKey:@"elements"];
    [answers setObject:ORMTestOrNil([form name]) forKey:@"name"];
    [answers setObject:[form entityName] forKey:@"entityName"];
    [answers setObject:ORMTestOrNil([form keyElement]) forKey:@"keyElement"];
    [answers setObject:[form readPlan] != nil ? [[form readPlan] text] : @"(nil)" forKey:@"readPlan"];
    [answers setObject:[form inputNames] forKey:@"inputNames"];

    var sevens = [self sevensOf:form],
        choices = @{},
        names = [form choiceNames];

    for (var i = 0; i < names.length; i++)
    {
        var none = nil,
            given = nil,
            all = [form choicesPlanNamed:names[i] values:@{} error:@ref(none)],
            by = [form choicesPlanNamed:names[i] values:sevens error:@ref(given)];

        [choices setObject:@{ @"dependsOn": [form elementsChoicesDependOn:names[i]], @"none": [self textOf:all error:none],
                              @"given": [self textOf:by error:given] } forKey:names[i]];
    }

    [answers setObject:names forKey:@"choiceNames"];
    [answers setObject:choices forKey:@"choices"];

    var noChoices = nil;

    [answers setObject:[self textOf:[form choicesPlanNamed:@"none-such" values:@{} error:@ref(noChoices)] error:noChoices] forKey:@"noChoices"];

    var identified = @{};

    names = [form identifiedNames];

    for (var i = 0; i < names.length; i++)
    {
        var error = nil,
            plan = [form identifyPlanNamed:names[i] values:sevens error:@ref(error)];

        [identified setObject:@{ @"elements": [form elementsIdentifying:names[i]], @"plan": [self textOf:plan error:error],
                                 @"unfound": [form unfoundMessageNamed:names[i]],
                                 @"noneOfNothing": [form noneIdentifying:names[i] in:@{}],
                                 @"noneOfSevens": [form noneIdentifying:names[i] in:sevens] } forKey:names[i]];
    }

    [answers setObject:names forKey:@"identifiedNames"];
    [answers setObject:identified forKey:@"identified"];

    var noIdentify = nil;

    [answers setObject:[self textOf:[form identifyPlanNamed:@"none-such" values:@{} error:@ref(noIdentify)] error:noIdentify] forKey:@"noIdentify"];

    var repeats = @{};

    names = [form repeatNames];

    for (var i = 0; i < names.length; i++)
        [repeats setObject:@{ @"from": ORMTestOrNil([form repeatFrom:names[i]]) } forKey:names[i]];

    [answers setObject:names forKey:@"repeatNames"];
    [answers setObject:repeats forKey:@"repeats"];
    [answers setObject:[form groups] forKey:@"groups"];
    [answers setObject:ORMTestOrNil([form action]) forKey:@"action"];
    [answers setObject:ORMTestOrNil([form messages]) forKey:@"messages"];
    [answers setObject:[form checkedWhereSubmitted] forKey:@"checkedWhereSubmitted"];
    [answers setObject:ORMTestOrNil([form linkElement]) forKey:@"linkElement"];
    [answers setObject:[form isList] forKey:@"isList"];
    [answers setObject:ORMTestOrNil([form subtype]) forKey:@"subtype"];
    [answers setObject:ORMTestOrNil([form sourceElement]) forKey:@"sourceElement"];
    [answers setObject:ORMTestOrNil([form sourceGroup]) forKey:@"sourceGroup"];
    [answers setObject:ORMTestOrNil([[form subtypeElement] name]) forKey:@"subtypeElement"];
    [answers setObject:[form instanceGiven:@{}] forKey:@"instanceGivenNothing"];

    var inputs = @{};

    names = [form inputNames];

    for (var i = 0; i < names.length; i++)
        [inputs setObject:@"given " + names[i] forKey:names[i]];

    [answers setObject:[form instanceGiven:inputs] forKey:@"instanceGivenInputs"];
    [answers setObject:row forKey:@"row"];
    [answers setObject:[form instanceOfRow:row] forKey:@"instanceOfRow"];
    [answers setObject:[form instanceWithAggregates:[self rowsInstanceOf:form]] forKey:@"aggregated"];
    [answers setObject:[form instance:@{ @"untouched": @"yes" } withOwnReads:[self ownRowsOf:form]] forKey:@"ownReads"];

    var errors = [self errorsOf:form],
        each = [];

    for (var i = 0; i < errors.length; i++)
        each.push([self errorsSaidOf:[form elementErrorsOf:errors[i]]]);

    var all = [self error:CPValidationMultipleErrorsError info:@{ CPDetailedErrorsKey: errors }];

    [answers setObject:each forKey:@"errorsEach"];
    [answers setObject:[self errorsSaidOf:[form elementErrorsOf:all]] forKey:@"errorsAll"];
    [answers setObject:[self errorsSaidOf:[form elementErrorsOf:nil]] forKey:@"errorsNone"];

    return answers;
}

/* The answers' differences from the oracle's, by key; a repeat's and a
   part's in turn. */
- (void)compare:(ORMForm)form with:(CPDictionary)expected where:(CPString)where into:(CPArray)mismatches
{
    var answers = [self answersOf:form row:[expected objectForKey:@"row"]],
        keys = [[expected allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var k = 0; k < keys.length; k++)
    {
        var key = keys[k],
            wanted = [expected objectForKey:key];

        if (key === @"repeats")
        {
            var names = [wanted allKeys];

            for (var n = 0; n < names.length; n++)
            {
                var repeat = [wanted objectForKey:names[n]];

                if ([repeat objectForKey:@"from"] !== [form repeatFrom:names[n]] && !([repeat objectForKey:@"from"] === @"(nil)" && [form repeatFrom:names[n]] == nil))
                    mismatches.push(where + @" repeat " + names[n] + @" from");

                if ([form repeatNamed:names[n]] == nil)
                    mismatches.push(where + @" has no repeat " + names[n]);
                else
                    [self compare:[form repeatNamed:names[n]] with:[repeat objectForKey:@"form"] where:where + @"/" + names[n] into:mismatches];
            }

            continue;
        }

        if (key === @"parts")
        {
            if ([[form parts] count] !== wanted.length)
                mismatches.push(where + @" parts: " + wanted.length + @" but " + [[form parts] count]);

            for (var p = 0; p < wanted.length && p < [[form parts] count]; p++)
                [self compare:[form parts][p] with:wanted[p] where:where + @" part " + p into:mismatches];

            continue;
        }

        var actual = [answers objectForKey:key];

        if (!(wanted === actual || (wanted != nil && wanted.isa && [wanted isEqual:actual])))
            mismatches.push(where + @" " + key + @": expected " + ORMPlanSaid(wanted) + @" but was " + ORMPlanSaid(actual));
    }
}

- (void)testEveryFormAnswersWhatORMKitsDoes
{
    var expected = ORMFixtureList(@"Forms.expected"),
        mismatches = [];

    [self assertTrue:[expected count] > 10 message:@"Forms.expected has forms"];

    for (var i = 0; i < [expected count]; i++)
    {
        var file = [expected[i] objectForKey:@"file"],
            error = nil,
            form = [ORMForm formWithPropertyList:ORMFixtureList(file) error:@ref(error)];

        if (form == nil)
            mismatches.push(file + @": " + [error localizedDescription]);
        else
            [self compare:form with:[expected[i] objectForKey:@"answers"] where:file into:mismatches];
    }

    [self assert:@"" equals:mismatches.join(@"\n")];
}

/* What is no form's table is refused, as ORMKit refuses it. */
- (void)testWhatIsNoFormIsRefused
{
    var cases = [
            [@"x", @"Not a form's table: it names its entity and its elements."],
            [@{ @"entity": @"A" }, @"Not a form's table: it names its entity and its elements."],
            [@{ @"entity": @"A", @"elements": [], @"format": 2 }, @"The form's table is of a later format."],
            [@{ @"entity": @"A", @"elements": [@{ @"kind": @"value" }] }, @"An element has a name."],
            [@{ @"entity": @"A", @"elements": [], @"repeats": @{ @"lines": @{ @"entity": @"B", @"elements": [] } } },
             @"The repeat lines names no link to the form."],
            [@{ @"entity": @"A", @"elements": [], @"read": @"x" }, @"Not a query plan: a plan is a dictionary."]
        ];

    for (var i = 0; i < cases.length; i++)
    {
        var error = nil;

        [self assertNull:[ORMForm formWithPropertyList:cases[i][0] error:@ref(error)]];
        [self assert:cases[i][1] equals:[error localizedDescription]];
    }
}

/* Registered forms are found by name; nil unregisters. */
- (void)testFormsAreFoundByName
{
    var form = [ORMForm formWithPropertyList:@{ @"entity": @"A", @"elements": [] } error:nil];

    [ORMForm registerForm:form named:@"Mine"];
    [self assert:form equals:[ORMForm formNamed:@"Mine" error:nil]];
    [ORMForm registerForm:nil named:@"Mine"];

    var error = nil;

    [self assertNull:[ORMForm formNamed:@"Mine" error:@ref(error)]];
    [self assert:@"No bundle has Mine.ormform." equals:[error localizedDescription]];
}

@end
