/*
 * ORMQueryODataTest.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A plan as requests to an OData service, and read through them, as
// ORMKit makes and reads them (Scripts/oracle.m): every fixture plan's
// request (Requests.expected), and the plans of Served.scenarios read page
// by page from the exchanges ORMKit had with ODataKit's service
// (Served.expected), replayed: a URL asked that ORMKit did not ask is
// answered 404.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <ORMRuntime/ORMQueryOData.j>
@import "ORMFixtures.j"

/* A transport that answers each URL as the service answered ORMKit, and
   keeps the URLs it was asked, in order. */
@implementation ORMTestReplayTransport : CPObject
{
    CPDictionary _answers;
    CPArray      _asked @accessors(readonly, getter=asked);
}

- (id)initWithExchanges:(CPArray)exchanges
{
    if (self = [super init])
    {
        _answers = @{};
        _asked = [];

        for (var i = 0; i < exchanges.length; i++)
            [_answers setObject:exchanges[i] forKey:[exchanges[i] objectForKey:@"url"]];
    }

    return self;
}

- (void)startExchange:(ODataExchange)exchange
{
    var url = [[[exchange request] URL] absoluteString],
        recorded = [_answers objectForKey:url],
        status = recorded != nil ? [recorded objectForKey:@"status"] : 404;

    _asked.push(url);
    [exchange setURLResponse:[[ODataURLResponse alloc] initWithURL:[[exchange request] URL] statusCode:status HTTPVersion:@"HTTP/1.1"
                                                      headerFields:@{ @"Content-Type": @"application/json" }]];
    [exchange setData:recorded != nil ? [recorded objectForKey:@"body"] : @"not recorded: " + url];

    if ([recorded objectForKey:@"error"] != nil)
        [exchange setError:[CPError errorWithDomain:@"ORMTestReplay" code:1
                                           userInfo:@{ CPLocalizedDescriptionKey: [recorded objectForKey:@"error"] }]];

    [exchange finish];
}

@end

@implementation ORMQueryODataTest : OJTestCase
{
    CPDictionary _models;
}

- (CPManagedObjectModel)modelAt:(CPString)path
{
    if (_models == nil)
        _models = @{};

    if ([_models objectForKey:path] == nil)
    {
        var url = [CPURL URLWithString:@"file://" + encodeURI(process.cwd()) + @"/Tests/Fixtures/" + path];

        [_models setObject:[[CPManagedObjectModel alloc] initWithContentsOfURL:url] forKey:path];
    }

    return [_models objectForKey:path];
}

/* The plan at the entry's place in its file. */
- (ORMQueryPlan)planOf:(CPDictionary)entry
{
    var list = ORMFixtureAt(ORMFixtureList([entry objectForKey:@"file"]), [entry objectForKey:@"at"]),
        error = nil,
        plan = [ORMQueryPlan planWithPropertyList:list error:@ref(error)];

    [self assertNotNull:plan message:[entry objectForKey:@"file"] + @" " + [entry objectForKey:@"at"] + @": " + [error localizedDescription]];

    return plan;
}

- (void)testEveryFixturePlansRequestIsORMKits
{
    var entries = ORMFixtureList(@"Requests.expected");

    [self assertTrue:entries.length > 40 message:@"the requests are recorded"];

    for (var i = 0; i < entries.length; i++)
    {
        var entry = entries[i],
            file = [entry objectForKey:@"file"],
            folder = file.substring(0, file.lastIndexOf("/")),
            modelName = folder.substring(folder.lastIndexOf("/") + 1),
            where = file + @" " + [entry objectForKey:@"at"].join("/"),
            error = nil,
            odata = [ORMQueryOData requestForPlan:[self planOf:entry] model:[self modelAt:folder + "/" + modelName + ".momd/" + modelName + ".mom"]
                                            error:@ref(error)];

        if ([entry objectForKey:@"error"] != nil)
        {
            [self assertNull:odata message:where];
            [self assert:[entry objectForKey:@"error"] equals:[error localizedDescription] message:where];
            continue;
        }

        [self assertNotNull:odata message:where + @": " + [error localizedDescription]];
        [self assert:[entry objectForKey:@"text"] equals:[odata requestText] message:where];
        [self assert:[entry objectForKey:@"query"] equals:[odata queryText] message:where];
        [self assert:[entry objectForKey:@"notes"] equals:[odata notes] message:where];
        [self assert:[entry objectForKey:@"complete"] equals:[odata isComplete] message:where];

        var url = [odata URLWithServiceRoot:[CPURL URLWithString:@"http://example.test/odata/"] error:nil];

        [self assert:[entry objectForKey:@"url"] || nil equals:url != nil ? [url absoluteString] : nil message:where];
    }
}

/* A row's value as the oracle says it. */
- (id)said:(id)value
{
    if (value == nil || value === [CPNull null])
        return @{ @"null": YES };

    if ([value isKindOfClass:[CPDecimalNumber class]])
        return @{ @"decimal": [value stringValue] };

    if ([value isKindOfClass:[CPDate class]])
        return @{ @"date": [value timeIntervalSince1970] };

    if (typeof value === "number" || typeof value === "string" || typeof value === "boolean")
        return value;

    return @{ @"other": [value description] };
}

/* Every page the cursor reads: { pages: { columnTitles, rows } each, the
   rows as the oracle says them; error, why one was not read }. The replay
   answers at once, so the pages are read before this returns. */
- (Object)pagesOf:(ORMQueryODataCursor)cursor size:(int)size
{
    var read = { pages: [], error: nil, done: NO };

    [self read:cursor size:size into:read guard:20];
    [self assertTrue:read.done message:@"read without waiting"];

    return read;
}

- (void)read:(ORMQueryODataCursor)cursor size:(int)size into:(Object)read guard:(int)guard
{
    if ([cursor atEnd] || guard === 0)
    {
        read.done = YES;

        return;
    }

    [cursor nextPage:size completion:function(page, error)
    {
        [self took:page error:error cursor:cursor size:size into:read guard:guard];
    }];
}

- (void)took:(ORMQueryResult)page error:(CPError)error cursor:(ORMQueryODataCursor)cursor size:(int)size into:(Object)read guard:(int)guard
{
    if (page == nil)
    {
        read.error = [error localizedDescription];
        read.done = YES;

        return;
    }

    var rows = [],
        pageRows = [page rows];

    for (var r = 0; r < pageRows.length; r++)
    {
        var values = [];

        for (var v = 0; v < pageRows[r].length; v++)
            values.push([self said:pageRows[r][v]]);

        rows.push(values);
    }

    read.pages.push(@{ @"columnTitles": [page columnTitles], @"rows": rows });
    [self read:cursor size:size into:read guard:guard - 1];
}

- (void)testServedPlansAreReadAsORMKitReadsThem
{
    var list = ORMFixtureList(@"Served.scenarios"),
        scenarios = [list objectForKey:@"scenarios"],
        expected = ORMFixtureList(@"Served.expected"),
        model = [self modelAt:[list objectForKey:@"model"]];

    [self assert:scenarios.length equals:expected.length message:@"a reading of each scenario"];

    for (var i = 0; i < scenarios.length; i++)
    {
        var scenario = scenarios[i],
            entry = expected[i],
            name = [scenario objectForKey:@"name"],
            error = nil,
            plan = [ORMQueryPlan planWithPropertyList:[scenario objectForKey:@"plan"] error:@ref(error)],
            odata = plan != nil ? [ORMQueryOData requestForPlan:plan model:model error:@ref(error)] : nil;

        [self assert:[entry objectForKey:@"name"] equals:name];
        [self assertNotNull:odata message:name + @": " + [error localizedDescription]];
        [self assert:[entry objectForKey:@"request"] equals:[odata requestText] message:name];

        var exchanges = [entry objectForKey:@"exchanges"],
            transport = [[ORMTestReplayTransport alloc] initWithExchanges:exchanges],
            read = [self pagesOf:[odata cursorWithTransport:transport serviceRoot:[CPURL URLWithString:@"http://example.test/odata/"]]
                            size:[scenario objectForKey:@"pageSize"]];

        [self assert:[exchanges valueForKey:@"url"] equals:[transport asked] message:name + @": the URLs asked"];
        [self assert:[entry objectForKey:@"error"] || nil equals:read.error message:name];
        [self assert:[entry objectForKey:@"pages"] equals:read.pages message:name];
    }
}

@end
