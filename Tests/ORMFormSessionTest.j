/*
 * ORMFormSessionTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// The form session coordinates its source: what it asks, with what, and
// what it does with the answers, which may come later; nothing waits.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMFormSession.j>

/* A source that answers from what it is told, at once or (later) when the
   test says so; and says what it was asked. */
@implementation ORMTestFormSource : CPObject
{
    BOOL         _later   @accessors(property=later);
    CPArray      _asked   @accessors(readonly, getter=asked);
    /* Instances by key, with their etags ("etag-" and the key). */
    CPDictionary _objects @accessors(readonly, getter=objects);
    CPDictionary _through @accessors(property=through);
    /* What a save answers: keys, errors, error; and the last one's
       anchors' prefixes. */
    CPArray      _saved    @accessors(property=saved);
    CPArray      _prefixes @accessors(readonly, getter=prefixes);
    CPArray      _pending;
}

- (id)init
{
    if (self = [super init])
    {
        _asked = [];
        _objects = @{};
        _through = @{};
        _pending = [];
    }

    return self;
}

/* The answers held back, given now, in the order asked; those asked
   meanwhile are held until the next. */
- (void)answer
{
    var now = _pending.splice(0, _pending.length);

    for (var i = 0; i < now.length; i++)
        now[i]();
}

- (void)give:(Function)answer
{
    if (_later)
        _pending.push(answer);
    else
        answer();
}

- (int)pendingCount
{
    return _pending.length;
}

- (void)readKey:(CPString)key form:(ORMForm)form completion:(Function)completion
{
    var read = [_objects objectForKey:key];

    _asked.push(@"read " + key + @" of " + [form entityName]);
    [self give:function() { completion(read, read != nil ? @"etag-" + key : nil, read != nil ? nil : nil); }];
}

- (void)choicesNamed:(CPString)name form:(ORMForm)form values:(CPDictionary)values completion:(Function)completion
{
    _asked.push(@"choices " + name + @" of " + [form entityName] + @" for " + [values objectForKey:@"vehicle"] + @"/" + [values objectForKey:@"amount"]);
    [self give:function() { completion([@"c1", @"c2"], nil); }];
}

- (void)identifiedKeyNamed:(CPString)name form:(ORMForm)form values:(CPDictionary)values completion:(Function)completion
{
    var email = [values objectForKey:@"customerEmail"];

    _asked.push(@"identify " + name + @" by " + email);
    [self give:function() { completion(email === @"ann@example.org" ? @"ann" : @"", nil); }];
}

- (void)throughValuesOf:(CPDictionary)values form:(ORMForm)form completion:(Function)completion
{
    var through = _through;

    _asked.push(@"through " + [values objectForKey:@"customer"]);
    [self give:function() { completion(through); }];
}

- (void)saveForms:(CPArray)forms instances:(CPArray)instances originals:(CPArray)originals etags:(CPArray)etags
         prefixes:(CPArray)prefixes completion:(Function)completion
{
    var answer = _saved,
        said = [];

    _prefixes = prefixes;

    for (var i = 0; i < forms.length; i++)
        said.push([forms[i] entityName] + @":" + [instances[i] objectForKey:@"name"] + @":"
            + (originals[i] === [CPNull null] ? @"new" : @"read") + @":" + (etags[i] === [CPNull null] ? @"-" : etags[i]));

    _asked.push(@"save " + said.join(@" "));
    [self give:function() { completion(answer[0], answer[1], answer[2]); }];
}

@end

@implementation ORMFormSessionTest : OJTestCase
{
    ORMForm            form;
    ORMTestFormSource  source;
    ORMFormSession     session;
}

- (void)setUp
{
    var list = @{
            @"format": 1, @"form": @"Order", @"entity": @"Order", @"key": @"id",
            @"elements": [
                @{ @"name": @"id", @"column": 0 },
                @{ @"name": @"vehicle", @"given": YES, @"role": @"given" },
                @{ @"name": @"customer", @"kind": @"reference", @"entity": @"Customer", @"key": @"email", @"written": YES },
                @{ @"name": @"customerEmail", @"identifies": @"customer", @"role": @"entered" },
                @{ @"name": @"customerName", @"role": @"shown" },
                @{ @"name": @"fuel", @"items": [@"Diesel", @"Petrol"], @"written": YES },
                @{ @"name": @"name", @"written": YES },
                @{ @"name": @"paid", @"type": @"xsd:boolean", @"written": YES },
                @{ @"name": @"total", @"type": @"xsd:decimal", @"role": @"calculated",
                   @"aggregate": @{ @"function": @"total", @"path": [@"lines", @"amount"] } }
            ],
            @"repeats": @{ @"lines": @{ @"entity": @"Line", @"link": @"order", @"elements": [
                @{ @"name": @"amount", @"written": YES },
                @{ @"name": @"unit", @"items": [@"l", @"kg"] },
                @{ @"name": @"item", @"kind": @"reference", @"entity": @"Item", @"key": @"code" } ] } },
            @"with": [ @{ @"form": @"NewSupplier", @"entity": @"Supplier", @"elements": [
                @{ @"name": @"name", @"written": YES }, @{ @"name": @"vehicle", @"given": YES } ] } ]
        },
        error = nil;

    form = [ORMForm formWithPropertyList:list error:@ref(error)];
    [self assertNotNull:form message:[error localizedDescription]];
    source = [[ORMTestFormSource alloc] init];
    [[source through] setObject:@"Ann" forKey:@"customerName"];
    session = [[ORMFormSession alloc] initWithForm:form given:@{ @"vehicle": @"V1" }];
    [session useSource:source];
}

/* Opened with its inputs: each element empty but those given, a flag
   entered false, a total over no rows 0; its other anchor's too. */
- (void)testItHoldsTheInstanceGiven
{
    [self assert:@"V1" equals:[session valueForElement:@"vehicle"]];
    [self assert:@"false" equals:[session valueForElement:@"paid"]];
    [self assert:@"0" equals:[session valueForElement:@"total"]];
    [self assert:@"" equals:[session valueForElement:@"name"]];
    [self assert:@"" equals:[session valueForElement:@"none-such"]];
    [self assert:[] equals:[session rowsOfRepeat:@"lines"]];
    [self assert:@"V1" equals:[[session valuesOfForm:@"NewSupplier"] objectForKey:@"vehicle"]];
    [self assert:@{} equals:[session errors]];
    [self assertNull:[session savedKey]];
}

/* A new one opens with what is shown through its references read. */
- (void)testANewOneOpensWithWhatIsShownThrough
{
    var opened = [];

    [session openWithCompletion:function(error) { opened.push(error); }];
    [self assert:[nil] equals:opened];
    [self assert:[@"through "] equals:[source asked]];
    [self assert:@"Ann" equals:[session valueForElement:@"customerName"]];
}

/* Opened on a key, nothing is there until the source answers; then the
   object's values, and its other anchor's of its key. */
- (void)testOpeningOnAKeyWaitsForNothing
{
    [[source objects] setObject:@{ @"id": @"O1", @"name": @"First" } forKey:@"O1"];
    [[source objects] setObject:@{ @"name": @"Acme" } forKey:@"S1"];
    [source setLater:YES];
    [session setKey:@"O1"];
    [session setKey:@"S1" ofForm:@"NewSupplier"];

    var opened = [];

    [session openWithCompletion:function(error) { opened.push(error); }];
    [self assert:[] equals:opened];
    [self assert:@"" equals:[session valueForElement:@"name"]];
    [source answer];
    [self assert:@"First" equals:[session valueForElement:@"name"]];
    [self assert:[] equals:opened];
    [source answer];
    [self assert:[nil] equals:opened];
    [self assert:@"First" equals:[session valueForElement:@"name"]];
    [self assert:@"Acme" equals:[[session valuesOfForm:@"NewSupplier"] objectForKey:@"name"]];
    [self assert:[@"read O1 of Order", @"read S1 of Supplier"] equals:[source asked]];
}

- (void)testAnObjectNotReadIsSaid
{
    var opened = [];

    [session setKey:@"none"];
    [session openWithCompletion:function(error) { opened.push([error localizedDescription]); }];
    [self assert:[@"The form's object could not be read."] equals:opened];

    opened = [];
    [session setKey:nil];
    [session setKey:@"none" ofForm:@"NewSupplier"];
    [session openWithCompletion:function(error) { opened.push([error localizedDescription]); }];
    [self assert:[@"The form's object could not be read."] equals:opened];
    [session setKey:nil ofForm:@"NewSupplier"];
    [session openWithCompletion:function(error) { opened.push(error); }];
    [self assert:[@"The form's object could not be read.", nil] equals:opened];
}

/* A value set: a plain one asks nothing; one that finds a reference finds
   it, then reads what is shown through it; a reference reads that. */
- (void)testValuesFindReferencesAndReadThrough
{
    var done = 0;

    [session setValue:@"Hello" forElement:@"name" completion:function() { done++; }];
    [self assert:1 equals:done];
    [self assert:[] equals:[source asked]];

    [source setLater:YES];
    [session setValue:@"ann@example.org" forElement:@"customerEmail" completion:function() { done++; }];
    [self assert:1 equals:done];
    [source answer];
    [self assert:1 equals:[source pendingCount]];
    [source answer];
    [self assert:2 equals:done];
    [self assert:@"ann" equals:[session valueForElement:@"customer"]];
    [self assert:@"Ann" equals:[session valueForElement:@"customerName"]];
    [self assert:[@"identify customer by ann@example.org", @"through ann"] equals:[source asked]];

    [source setLater:NO];
    [session setValue:@"bob@example.org" forElement:@"customerEmail" completion:function() { done++; }];
    [self assert:@"" equals:[session valueForElement:@"customer"]];
    [session setValue:nil forElement:@"customer" completion:function() { done++; }];
    [self assert:4 equals:done];
    [self assert:@"" equals:[session valueForElement:@"customer"]];
}

/* Choices: the model's list at once, else the source's for the values; in
   a repeat's row, its values over the form's. */
- (void)testChoicesAreTheListsOrTheSources
{
    var answers = [];

    [session choicesNamed:@"fuel" completion:function(keys, error) { answers.push(keys); }];
    [session choicesNamed:@"customer" completion:function(keys, error) { answers.push(keys); }];
    [session setRows:[@{ @"amount": @"2.5" }, @{ @"amount": @"x" }] forRepeat:@"lines"];
    [session choicesNamed:@"unit" inRepeat:@"lines" row:0 completion:function(keys, error) { answers.push(keys); }];
    [session choicesNamed:@"item" inRepeat:@"lines" row:0 completion:function(keys, error) { answers.push(keys); }];
    [session choicesNamed:@"item" inRepeat:@"lines" row:7 completion:function(keys, error) { answers.push(keys); }];
    [session choicesNamed:@"item" inRepeat:@"none" row:0 completion:function(keys, error) { answers.push([error localizedDescription]); }];
    [self assert:[[@"Diesel", @"Petrol"], [@"c1", @"c2"], [@"l", @"kg"], [@"c1", @"c2"], [@"c1", @"c2"], @"The form has no repeat none."]
          equals:answers];
    [self assert:[@"choices customer of Order for V1/null", @"choices item of Line for V1/2.5", @"choices item of Line for V1/null"]
          equals:[source asked]];
}

/* Rows set: what is worked out over them, again. */
- (void)testRowsSetWorkOutTheTotals
{
    [session setRows:[@{ @"amount": @"2.5" }, @{ @"amount": @"1.25" }, @{ @"amount": @"" }] forRepeat:@"lines"];
    [self assert:@"3.75" equals:[session valueForElement:@"total"]];
    [self assert:3 equals:[[session rowsOfRepeat:@"lines"] count]];
    [session setRows:nil forRepeat:@"lines"];
    [self assert:@"0" equals:[session valueForElement:@"total"]];
}

/* Saved as one, the form's own first; refused, what each is refused for;
   not sent, why; done, each read back, its key the result, and a save
   after sends what was read and its version. */
- (void)testSavingIsOneAndReadsBack
{
    var answers = [];

    [session setValue:@"Mine" forElement:@"name" completion:function() {}];
    [session setValue:@"Acme" forElement:@"name" ofForm:@"NewSupplier"];
    [source setSaved:[nil, @{ @"name": @"Too short.", @"NewSupplier/name": @"Taken." }, nil]];
    [session saveWithCompletion:function(saved, error) { answers.push([saved, error]); }];
    [self assert:[[NO, nil]] equals:answers];
    [self assert:@"Too short." equals:[[session errors] objectForKey:@"name"]];
    [self assert:[@"save Order:Mine:new:- Supplier:Acme:new:-"] equals:[source asked]];

    var notSent = [CPError errorWithDomain:@"test" code:1 userInfo:nil];

    [source setSaved:[nil, nil, notSent]];
    [session saveWithCompletion:function(saved, error) { answers.push([saved, error]); }];
    [self assert:[NO, notSent] equals:answers[1]];
    [self assert:@{} equals:[session errors]];

    [[source objects] setObject:@{ @"id": @"O9", @"name": @"Mine, saved" } forKey:@"O9"];
    [[source objects] setObject:@{ @"name": @"Acme, saved" } forKey:@"S9"];
    [source setSaved:[[@"O9", @"S9"], nil, nil]];
    [source setLater:YES];
    [session saveWithCompletion:function(saved, error) { answers.push([saved, error]); }];
    [self assert:2 equals:answers.length];
    [source answer];
    [self assert:2 equals:answers.length];
    [source answer];
    [self assert:2 equals:answers.length];
    [source answer];
    [self assert:[YES, nil] equals:answers[2]];
    [self assert:@"O9" equals:[session savedKey]];
    [self assert:@"S9" equals:[session savedKeyOfForm:@"NewSupplier"]];
    [self assert:@"Mine, saved" equals:[session valueForElement:@"name"]];
    [self assert:@"Acme, saved" equals:[[session valuesOfForm:@"NewSupplier"] objectForKey:@"name"]];

    [source setLater:NO];
    [source setSaved:[[@"O9", @""], nil, nil]];
    [session saveWithCompletion:function(saved, error) { answers.push([saved, error]); }];
    [self assert:@"save Order:Mine, saved:read:etag-O9 Supplier:Acme, saved:read:etag-S9" equals:[source asked][5]];
    [self assert:@"" equals:[session savedKeyOfForm:@"NewSupplier"]];
}

/* Several sessions saved as one, through the source they share: their
   anchors in one save, each's errors after its place ("1/"); refused, each
   session told its own, as its own save says it; done, each read back. A
   session of another source, or one that submits, is not saved with
   them. */
- (void)testSeveralSessionsAreSavedAsOne
{
    var answers = [],
        other = [[ORMFormSession alloc] initWithForm:form given:@{ @"vehicle": @"V2" }];

    [other useSource:source];
    [session setValue:@"Mine" forElement:@"name" completion:function() {}];
    [session setValue:@"Acme" forElement:@"name" ofForm:@"NewSupplier"];
    [other setValue:@"Yours" forElement:@"name" completion:function() {}];
    [other setValue:@"Bolt" forElement:@"name" ofForm:@"NewSupplier"];
    [source setSaved:[nil, @{ @"1/name": @"Too short.", @"1/NewSupplier/name": @"Taken.", @"1/": @"Not today." }, nil]];
    [ORMFormSession saveSessions:[session, other] completion:function(saved, error) { answers.push([saved, error]); }];
    [self assert:[[NO, nil]] equals:answers];
    [self assert:[@"save Order:Mine:new:- Supplier:Acme:new:- Order:Yours:new:- Supplier:Bolt:new:-"] equals:[source asked]];
    [self assert:[@"0/", @"0/NewSupplier/", @"1/", @"1/NewSupplier/"] equals:[source prefixes]];
    [self assert:@{} equals:[session errors]];
    [self assert:@{ @"name": @"Too short.", @"NewSupplier/name": @"Taken.", @"": @"Not today." } equals:[other errors]];

    [[source objects] setObject:@{ @"id": @"O1", @"name": @"Mine, saved" } forKey:@"O1"];
    [[source objects] setObject:@{ @"id": @"O2", @"name": @"Yours, saved" } forKey:@"O2"];
    [source setSaved:[[@"O1", @"S1", @"O2", @"S2"], nil, nil]];
    [ORMFormSession saveSessions:[session, other] completion:function(saved, error) { answers.push([saved, error]); }];
    [self assert:[YES, nil] equals:answers[1]];
    [self assert:@"O1" equals:[session savedKey]];
    [self assert:@"S1" equals:[session savedKeyOfForm:@"NewSupplier"]];
    [self assert:@"O2" equals:[other savedKey]];
    [self assert:@"S2" equals:[other savedKeyOfForm:@"NewSupplier"]];
    [self assert:@"Yours, saved" equals:[other valueForElement:@"name"]];
    [self assert:@{} equals:[other errors]];

    /* One alone: its errors as they are, no place before them. */
    [session saveWithCompletion:function(saved, error) { answers.push([saved, error]); }];
    [self assert:[@"", @"NewSupplier/"] equals:[source prefixes]];

    var elsewhere = [[ORMFormSession alloc] initWithForm:form given:@{}],
        asked = [source asked].length;

    [elsewhere useSource:[[ORMTestFormSource alloc] init]];
    [ORMFormSession saveSessions:[session, elsewhere] completion:function(saved, error) { answers.push([saved, error]); }];
    [self assert:NO equals:answers[3][0]];
    [self assertNotNull:answers[3][1]];
    [self assert:asked equals:[source asked].length message:@"nothing asked"];

    [ORMFormSession saveSessions:[] completion:function(saved, error) { answers.push([saved, error]); }];
    [self assert:[YES, nil] equals:answers[4]];
}

/* Submitted, not saved: refused by element, or done with what it made,
   else the form's key. */
- (void)testSubmittingHandsTheValuesOver
{
    var answers = [],
        handed = [];

    [session setValue:@"K7" forElement:@"id" completion:function() {}];
    [session setSubmitting:function(values, made)
    {
        handed.push([values objectForKey:@"vehicle"]);
        return handed.length === 1 ? @{ @"lines[1].amount": @"Too much." } : nil;
    }];
    [session saveWithCompletion:function(saved, error) { answers.push(saved); }];
    [self assert:@"Too much." equals:[[session errors] objectForKey:@"lines[1].amount"]];
    [session saveWithCompletion:function(saved, error) { answers.push(saved); }];
    [self assert:@"K7" equals:[session savedKey]];
    [session setSubmitting:function(values, made)
    {
        @deref(made) = @"Made";
        return @{};
    }];
    [session saveWithCompletion:function(saved, error) { answers.push(saved); }];
    [self assert:@"Made" equals:[session savedKey]];
    [self assert:[NO, YES, YES] equals:answers];
    [self assert:[@"V1", @"V1"] equals:handed];
    [self assert:[] equals:[source asked]];
}

@end
