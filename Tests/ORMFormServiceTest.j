/*
 * ORMFormServiceTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// What a form asks of its model's OData service, as ORMKit asks it
// (Scripts/oracle.m, FormRequests.expected): the read, each repeat's rows,
// choices and references found; a save of the oracle's sample values, new
// and changed; its action; what error bodies say by element. And the
// service as a session's source, over a transport that answers as a
// service would.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMFormSession.j>
@import "ORMFixtures.j"

/* JSON as the oracle lists it: { null }, { decimal } where a property list
   cannot say it. */
function ORMTestListedJSON(json)
{
    if (json == nil || json === [CPNull null])
        return @{ @"null": YES };

    if (json.isa && [json isKindOfClass:[CPDecimalNumber class]])
        return @{ @"decimal": [json stringValue] };

    if (Array.isArray(json))
    {
        var listed = [];

        for (var i = 0; i < json.length; i++)
            listed.push(ORMTestListedJSON(json[i]));

        return listed;
    }

    if (typeof json === "object" && json.isa === undefined)
    {
        var dictionary = @{},
            keys = Object.keys(json);

        for (var i = 0; i < keys.length; i++)
            [dictionary setObject:ORMTestListedJSON(json[keys[i]]) forKey:keys[i]];

        return dictionary;
    }

    return json;
}

/* Every string a scenario gives, at any depth. */
function ORMTestStringsOf(value, strings)
{
    if (typeof value === "string")
        strings[value] = YES;
    else if (Array.isArray(value))
        for (var i = 0; i < value.length; i++)
            ORMTestStringsOf(value[i], strings);
    else if (value != nil && value.isa && [value isKindOfClass:[CPDictionary class]])
    {
        var keys = [value allKeys];

        for (var i = 0; i < keys.length; i++)
            ORMTestStringsOf([value objectForKey:keys[i]], strings);
    }

    return strings;
}

/* The requests, each key made for a new object (a UUID the scenario never
   gave) said "(made)": a new one each run. The oracle says them so. */
function ORMTestMadeKeysSaid(value, given)
{
    if (typeof value === "string")
        return !given[value] && /^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$/.test(value) ? @"(made)" : value;

    if (Array.isArray(value))
        return value.map(function(each) { return ORMTestMadeKeysSaid(each, given); });

    if (value != nil && value.isa && [value isKindOfClass:[CPDictionary class]])
    {
        var said = @{},
            keys = [value allKeys];

        for (var i = 0; i < keys.length; i++)
            [said setObject:ORMTestMadeKeysSaid([value objectForKey:keys[i]], given) forKey:keys[i]];

        return said;
    }

    return value;
}

/* A transport that answers each request with the next answer of a script
   ({ status, body }; status 0, no response), and keeps the requests as the
   oracle does: the method, the URL, the headers a save sets, the body. */
@implementation ORMTestAnsweringTransport : CPObject
{
    CPArray _answers  @accessors(readonly, getter=answers);
    CPArray _requests @accessors(readonly, getter=requests);
}

- (id)initWithAnswers:(CPArray)answers
{
    if (self = [super init])
    {
        _answers = answers.slice();
        _requests = [];
    }

    return self;
}

- (void)startExchange:(ODataExchange)exchange
{
    var request = [exchange request],
        answer = _answers.length > 0 ? _answers.shift() : @{ @"status": 500, @"body": @"" };

    var headers = @{},
        names = [@"Content-Type", @"Prefer", @"If-Match", @"Accept"],
        text = [request HTTPBody];

    for (var i = 0; i < names.length; i++)
        if ([request valueForHTTPHeaderField:names[i]] != nil)
            [headers setObject:[request valueForHTTPHeaderField:names[i]] forKey:names[i]];

    _requests.push(@{ @"method": [request HTTPMethod] || @"GET", @"url": [[request URL] absoluteString], @"headers": headers,
                      @"body": typeof text === "string" && text.length > 0 ? ORMTestListedJSON(JSON.parse(text)) : @"(none)" });

    var status = [answer objectForKey:@"status"];

    [exchange setURLResponse:status !== 0 ? [[ODataURLResponse alloc] initWithURL:[request URL] statusCode:status HTTPVersion:@"HTTP/1.1"
                                                                    headerFields:@{ @"Content-Type": @"application/json" }]
                                          : nil];
    [exchange setData:[answer objectForKey:@"body"]];
    [exchange finish];
}

@end

@implementation ORMFormServiceTest : OJTestCase

- (CPManagedObjectModel)modelAt:(CPString)path
{
    var url = [CPURL URLWithString:@"file://" + encodeURI(process.cwd()) + @"/Tests/Fixtures/" + path];

    return [[CPManagedObjectModel alloc] initWithContentsOfURL:url];
}

- (id)listed:(ORMFormRequest)request error:(CPError)error
{
    if (request == nil)
        return @{ @"error": [error localizedDescription] || @"" };

    return @{ @"method": [request method], @"path": [request path], @"headers": [request headers], @"body": ORMTestListedJSON([request body]) };
}

/* The errors as the oracle says them: the form's own under "(form)". */
- (CPDictionary)said:(CPDictionary)errors
{
    var said = [errors mutableCopy];

    if ([said objectForKey:@""] != nil)
    {
        [said setObject:[said objectForKey:@""] forKey:@"(form)"];
        [said removeObjectForKey:@""];
    }

    return said;
}

- (CPString)textOf:(ORMQueryOData)request error:(CPError)error
{
    return request != nil ? [request requestText] : @"error: " + ([error localizedDescription] || @"");
}

- (void)testEachFormAsksTheServiceAsORMKitDoes
{
    var entries = ORMFixtureList(@"FormRequests.expected");

    [self assertTrue:entries.length > 10 message:@"the forms are recorded"];

    for (var i = 0; i < entries.length; i++)
    {
        var entry = entries[i],
            file = [entry objectForKey:@"file"],
            expected = [entry objectForKey:@"answers"],
            model = [self modelAt:[entry objectForKey:@"model"]],
            error = nil,
            form = [ORMForm formWithPropertyList:ORMFixtureList(file) error:@ref(error)],
            first = [[expected objectForKey:@"samples"] objectForKey:@"first"],
            second = [[expected objectForKey:@"samples"] objectForKey:@"second"],
            key = [first objectForKey:[form keyElement] || @""] || @"7";

        [self assertNotNull:form message:file + @": " + [error localizedDescription]];

        error = nil;
        [self assert:[expected objectForKey:@"read"] equals:[self textOf:[form readRequestForKey:key model:model error:@ref(error)] error:error]
             message:file + @" read"];

        var names = [form repeatNames];

        for (var n = 0; n < names.length; n++)
        {
            error = nil;
            [self assert:[[expected objectForKey:@"repeats"] objectForKey:names[n]]
                  equals:[self textOf:[form rowsRequestOfRepeat:names[n] linkedTo:key model:model error:@ref(error)] error:error]
                 message:file + @" repeat " + names[n]];
        }

        names = [form choiceNames];

        for (var n = 0; n < names.length; n++)
        {
            error = nil;
            [self assert:[[expected objectForKey:@"choices"] objectForKey:names[n]]
                  equals:[self textOf:[form choicesRequestNamed:names[n] values:first model:model error:@ref(error)] error:error]
                 message:file + @" choices " + names[n]];
        }

        names = [form identifiedNames];

        for (var n = 0; n < names.length; n++)
        {
            error = nil;
            [self assert:[[expected objectForKey:@"identify"] objectForKey:names[n]]
                  equals:[self textOf:[form identifyRequestNamed:names[n] values:first model:model error:@ref(error)] error:error]
                 message:file + @" identify " + names[n]];
        }

        error = nil;
        [self assert:[expected objectForKey:@"saveNew"]
              equals:[self listed:[form saveRequestFor:first original:nil etag:nil model:model error:@ref(error)] error:error]
             message:file + @" saved new"];
        error = nil;
        [self assert:[expected objectForKey:@"saveChanged"]
              equals:[self listed:[form saveRequestFor:second original:first etag:@"W/\"3\"" model:model error:@ref(error)] error:error]
             message:file + @" saved changed"];
        error = nil;
        [self assert:[expected objectForKey:@"action"]
              equals:[self listed:[form actionRequestFor:first model:model error:@ref(error)] error:error]
             message:file + @" action"];

        var refusals = [expected objectForKey:@"refusals"],
            bodies = [[expected objectForKey:@"refusal"], @"{\"error\":{\"code\":\"409\",\"message\":\"Changed meanwhile.\"}}", @"not json"];

        for (var b = 0; b < bodies.length; b++)
            [self assert:refusals[b] equals:[self said:[form elementErrorsOfResponse:bodies[b] model:model]] message:file + @" refusal " + b];
    }
}

- (id)orNil:(id)value
{
    return value != nil ? value : @"(nil)";
}

- (id)given:(id)value
{
    return value === @"(none)" ? [CPNull null] : value;
}

/* The form of each file, and the model beside the first. */
- (CPArray)formsOf:(CPArray)files
{
    var forms = [];

    for (var i = 0; i < files.length; i++)
        forms.push([ORMForm formWithPropertyList:ORMFixtureList(files[i]) error:nil]);

    return forms;
}

- (CPManagedObjectModel)modelBeside:(CPString)file
{
    var folder = file.substring(0, file.lastIndexOf("/")),
        name = folder.substring(folder.lastIndexOf("/") + 1);

    return [self modelAt:folder + @"/" + name + @".momd/" + name + @".mom"];
}

/* What the scenario asks of the service, answered: as the oracle says it. */
- (CPDictionary)answerOf:(CPDictionary)scenario service:(ORMFormService)service forms:(CPArray)forms
{
    var op = [scenario objectForKey:@"op"],
        values = [[scenario objectForKey:@"instances"] firstObject],
        name = [scenario objectForKey:@"choice"],
        answer = nil;

    if (op === @"save")
    {
        var originals = [],
            etags = [],
            given = [scenario objectForKey:@"originals"],
            tags = [scenario objectForKey:@"etags"];

        for (var i = 0; i < given.length; i++)
            originals.push([self given:given[i]]);

        for (var i = 0; i < tags.length; i++)
            etags.push([self given:tags[i]]);

        /* Each anchor's errors after its prefix: a session's own, but
           where the scenario gives several sessions' ("1/"). */
        var prefixes = [scenario objectForKey:@"prefixes"] || [ORMForm errorPrefixesOf:forms after:@""];

        [service saveForms:forms instances:[scenario objectForKey:@"instances"] originals:originals etags:etags prefixes:prefixes
                completion:function(keys, errors, error)
        {
            answer = @{ @"keys": [self orNil:keys], @"errors": errors != nil ? [self said:errors] : @"(nil)",
                        @"error": [self orNil:[error localizedDescription]] };
        }];
    }
    else if (op === @"read")
        [service readKey:[scenario objectForKey:@"key"] form:forms[0] completion:function(instance, etag, error)
        {
            answer = @{ @"instance": [self orNil:instance], @"etag": [self orNil:etag], @"error": [self orNil:[error localizedDescription]] };
        }];
    else if (op === @"choices")
        [service choicesNamed:name form:forms[0] values:values completion:function(keys, error)
        {
            answer = @{ @"keys": [self orNil:keys], @"error": [self orNil:[error localizedDescription]] };
        }];
    else
        [service identifiedKeyNamed:name form:forms[0] values:values completion:function(key, error)
        {
            answer = @{ @"key": [self orNil:key], @"error": [self orNil:[error localizedDescription]] };
        }];

    return answer || @{ @"error": @"no answer" };
}

- (void)testTheServiceAsASourceAsksAndAnswersAsORMKits
{
    var scenarios = ORMFixtureList(@"FormService.scenarios"),
        expected = ORMFixtureList(@"FormService.expected");

    [self assert:scenarios.length equals:expected.length message:@"an answer of each scenario"];

    for (var i = 0; i < scenarios.length; i++)
    {
        var scenario = scenarios[i],
            entry = expected[i],
            name = [scenario objectForKey:@"name"],
            files = [scenario objectForKey:@"forms"],
            transport = [[ORMTestAnsweringTransport alloc] initWithAnswers:[scenario objectForKey:@"answers"]],
            service = [[ORMFormService alloc] initWithServiceRoot:[CPURL URLWithString:@"http://example.test/odata/"]
                                                            model:[self modelBeside:files[0]] transport:transport],
            answer = [self answerOf:scenario service:service forms:[self formsOf:files]];

        [self assert:[entry objectForKey:@"name"] equals:name];
        [self assert:[entry objectForKey:@"requests"] equals:ORMTestMadeKeysSaid([transport requests], ORMTestStringsOf(scenario, {}))
             message:name + @": the requests"];
        [self assert:[entry objectForKey:@"answer"] equals:answer message:name];
        [self assert:[entry objectForKey:@"unanswered"] equals:[transport answers].length message:name + @": the answers used"];
    }
}

/* A session given the service: a new vehicle saved, then read back. */
- (void)testASessionSavesThroughTheService
{
    var key = @"00000000-0000-4000-8000-000000000009",
        answers = [@{ @"status": 201, @"body": JSON.stringify({ Id: key, Plate: "ABC 123" }) },
                   @{ @"status": 200, @"body": JSON.stringify({ value: [{ Id: key, Plate: "ABC 123", "@odata.etag": "W/\"1\"" }] }) }],
        transport = [[ORMTestAnsweringTransport alloc] initWithAnswers:answers],
        session = [[ORMFormSession alloc] initWithForm:[ORMForm formWithPropertyList:ORMFixtureList(@"Fleet/NewVehicle.ormform") error:nil]
                                                 given:nil],
        saved = nil;

    [session useServiceRoot:[CPURL URLWithString:@"http://example.test/odata/"] model:[self modelBeside:@"Fleet/NewVehicle.ormform"]
                  transport:transport];
    [session setValue:@"ABC 123" forElement:@"plate" completion:function() { }];
    [session saveWithCompletion:function(done, error) { saved = done; }];

    var requests = [transport requests];

    [self assertTrue:saved message:@"saved"];
    [self assert:2 equals:requests.length];
    [self assert:@"POST" equals:[requests[0] objectForKey:@"method"]];
    [self assert:@"http://example.test/odata/Vehicles" equals:[requests[0] objectForKey:@"url"]];
    /* Its key made here, the service's answer read back. */
    [self assert:@{ @"Id": @"(made)", @"Plate": @"ABC 123" } equals:ORMTestMadeKeysSaid([requests[0] objectForKey:@"body"], {})];
    [self assert:@"GET" equals:[requests[1] objectForKey:@"method"]];
    [self assert:key equals:[session valueForElement:@"id"]];
}

@end
