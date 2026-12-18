/*
 * ORMFormService.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A form's source at the model's OData service (ORMFormSession.j's
// ORMFormSource): read as the form's requests (ORMForm+Service.j), a page
// at a time, and saved as one request, or as a $batch of one change set
// where the form has other anchors; submitted to the form's action where
// it has one. Its names are the model's, its requests sent by the
// transport (ODataKit's default, XMLHttpRequest, where none is given).
// Each answer comes when the service's has.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import <ODataKit/ODataTransport.j>
@import "ORMForm+Service.j"

/* A value of the service's JSON as the values have it: an object's (a
   reference's) by its key. */
var ORMFormJSONText = function(value, keyName)
{
    if (Array.isArray(value))
        return ORMFormJSONText(value[0], keyName);

    if (value == nil || value === [CPNull null])
        return @"";

    if (ORMFormIsServiceObject(value))
    {
        var wanted = (keyName || @"").toLowerCase(),
            names = Object.keys(value);

        for (var i = 0; i < names.length; i++)
            if (names[i].toLowerCase() === wanted)
                return ORMFormJSONText(value[names[i]], nil);

        return @"";
    }

    if (typeof value === "string")
        return value;

    if (typeof value === "number" || typeof value === "boolean")
        return String(value);

    return [value respondsToSelector:@selector(stringValue)] ? [value stringValue] : @"";
};

/* Whether the value is a JSON object the service answered. */
var ORMFormIsServiceObject = function(value)
{
    return value != nil && typeof value === "object" && !Array.isArray(value) && value.isa === undefined;
};

/* The JSON of an answer's text: nil for none, or not JSON. */
var ORMFormJSONOf = function(text)
{
    try
    {
        return typeof text === "string" && text.length > 0 ? JSON.parse(text) : nil;
    }
    catch (e)
    {
        return nil;
    }
};

var ORMFormServiceError = function(text)
{
    return [CPError errorWithDomain:ORMFormErrorDomain code:2 userInfo:@{ CPLocalizedDescriptionKey: text }];
};

/* An exchange's status: 0 for none. */
var ORMFormStatusOf = function(exchange)
{
    var response = [exchange URLResponse];

    return [response isKindOfClass:[CPHTTPURLResponse class]] ? [response statusCode] : 0;
};

/* An anchor's errors, by its elements, its prefix before them. */
function ORMFormErrorsAfter(/* CPString */ prefix, /* CPDictionary */ errors)
{
    if (!prefix)
        return errors;

    var said = @{},
        keys = [errors allKeys];

    for (var i = 0; i < keys.length; i++)
        [said setObject:[errors objectForKey:keys[i]] forKey:prefix + keys[i]];

    return said;
}

@implementation ORMFormService : CPObject
{
    CPURL                _serviceRoot @accessors(readonly, getter=serviceRoot);
    CPManagedObjectModel _model       @accessors(readonly, getter=model);
    id                   _transport;
}

- (id)initWithServiceRoot:(CPURL)root model:(CPManagedObjectModel)model transport:(id)transport
{
    if (self = [super init])
    {
        _serviceRoot = root;
        _model = model;
        _transport = transport || ODataDefaultTransport();
    }

    return self;
}

#pragma mark Requests

/* The request sent: completion(exchange) once it is finished. */
- (void)send:(CPURLRequest)request completion:(Function)completion
{
    var exchange = [[ODataExchange alloc] initWithRequest:request target:self action:@selector(exchangeDidFinish:)];

    [exchange setContext:completion];
    [_transport startExchange:exchange];
}

- (void)exchangeDidFinish:(ODataExchange)exchange
{
    var completion = [exchange context];

    [exchange setContext:nil];

    if (completion != nil)
        completion(exchange);
}

/* Every row the request reads from the service, and its objects:
   completion(rows, objects, error). */
- (void)rowsOf:(ORMQueryOData)request completion:(Function)completion
{
    var cursor = [request cursorWithTransport:_transport serviceRoot:_serviceRoot];

    [self nextPageOf:cursor rows:[] objects:[] completion:completion];
}

- (void)nextPageOf:(ORMQueryODataCursor)cursor rows:(CPArray)rows objects:(CPArray)objects completion:(Function)completion
{
    if ([cursor atEnd])
        return completion(rows, objects, nil);

    [cursor nextPage:100 completion:function(page, error)
    {
        if (page == nil && error != nil)
            return completion(nil, nil, error);

        [rows addObjectsFromArray:[page rows] || []];
        [objects addObjectsFromArray:[page objects] || []];
        [self nextPageOf:cursor rows:rows objects:objects completion:completion];
    }];
}

/* The keys of the rows read: each row's first column's, once, in order. */
- (CPArray)keysOfRows:(CPArray)rows keyName:(CPString)keyName
{
    var keys = [];

    for (var i = 0; i < rows.length; i++)
    {
        var key = ORMFormJSONText(rows[i][0], keyName);

        if (key.length > 0 && keys.indexOf(key) === -1)
            keys.push(key);
    }

    return keys;
}

#pragma mark Reading

/* completion(instance, etag, error). */
- (void)readKey:(CPString)key form:(ORMForm)form completion:(Function)completion
{
    var error = nil,
        request = [form readRequestForKey:key model:_model error:@ref(error)];

    if (request == nil)
        return completion(nil, nil, error);

    [self rowsOf:request completion:function(rows, objects, rowsError)
    {
        [self read:rows objects:objects error:rowsError key:key form:form completion:completion];
    }];
}

- (void)read:(CPArray)rows objects:(CPArray)objects error:(CPError)error key:(CPString)key form:(ORMForm)form completion:(Function)completion
{
    if (rows == nil)
        return completion(nil, nil, error);

    if (rows.length === 0)
        return completion(nil, nil, ORMFormServiceError(@"There is no " + [form entityName] + @" " + key + @"."));

    var object = objects[0],
        etag = ORMFormIsServiceObject(object) && typeof object["@odata.etag"] === "string" ? object["@odata.etag"] : nil;

    [self ownReadsOf:form key:key instance:[form instanceOfRow:rows[0]] completion:function(instance, ownError)
    {
        if (instance == nil)
            return completion(nil, nil, ownError);

        [self repeatsOf:form names:[form repeatNames] index:0 key:key instance:[instance mutableCopy] completion:function(whole, repeatsError)
        {
            completion(whole != nil ? [form instanceWithAggregates:whole] : nil, etag, repeatsError);
        }];
    }];
}

/* The instance with what the form reads on its own, by the key: a derived
   value, a set of choices. completion(instance, error). */
- (void)ownReadsOf:(ORMForm)form key:(CPString)key instance:(CPDictionary)instance completion:(Function)completion
{
    var reading = [],
        elements = [form elements];

    for (var i = 0; i < elements.length; i++)
        if ([elements[i] read] != nil)
            reading.push(elements[i]);

    [self read:reading index:0 of:form key:key own:@{} instance:instance completion:completion];
}

- (void)read:(CPArray)elements index:(int)index of:(ORMForm)form key:(CPString)key own:(CPDictionary)own
    instance:(CPDictionary)instance completion:(Function)completion
{
    if (index === elements.length)
        return completion([form instance:instance withOwnReads:own], nil);

    var element = elements[index],
        error = nil,
        plan = [[element read] planBinding:[CPDictionary dictionaryWithObject:key || @"" forKey:[form keyElement] || @""] error:@ref(error)],
        request = plan != nil ? [ORMQueryOData requestForPlan:plan model:_model error:@ref(error)] : nil;

    if (request == nil)
        return completion(nil, error);

    [self rowsOf:request completion:function(rows, objects, rowsError)
    {
        if (rows == nil)
            return completion(nil, rowsError);

        [own setObject:rows forKey:[element name]];
        [self read:elements index:index + 1 of:form key:key own:own instance:instance completion:completion];
    }];
}

/* Each repeat's rows, from the one at the index on, linked to the anchor
   or to what the form reads the key of. */
- (void)repeatsOf:(ORMForm)form names:(CPArray)names index:(int)index key:(CPString)key instance:(CPDictionary)instance
       completion:(Function)completion
{
    if (index === names.length)
        return completion(instance, nil);

    var name = names[index],
        from = [form repeatFrom:name],
        linked = from != nil ? ORMFormTextOf([instance objectForKey:from]) : key;

    if (linked == nil || linked.length === 0)
    {
        [instance setObject:[] forKey:name];

        return [self repeatsOf:form names:names index:index + 1 key:key instance:instance completion:completion];
    }

    var error = nil,
        request = [form rowsRequestOfRepeat:name linkedTo:linked model:_model error:@ref(error)];

    if (request == nil)
        return completion(nil, error);

    [self rowsOf:request completion:function(rows, objects, rowsError)
    {
        if (rows == nil)
            return completion(nil, rowsError);

        [self rowsOfRepeat:[form repeatNamed:name] read:rows index:0 seen:{} found:[] completion:function(found, foundError)
        {
            if (found == nil)
                return completion(nil, foundError);

            [instance setObject:found forKey:name];
            [self repeatsOf:form names:names index:index + 1 key:key instance:instance completion:completion];
        }];
    }];
}

/* A repeat's rows from the one at the index on, each once, with its own
   reads (an answer's options). completion(found, error). */
- (void)rowsOfRepeat:(ORMForm)repeat read:(CPArray)rows index:(int)index seen:(Object)seen found:(CPArray)found completion:(Function)completion
{
    if (index === rows.length)
        return completion(found, nil);

    var each = [repeat instanceOfRow:rows[index]],
        rowKey = ORMFormTextOf([each objectForKey:[repeat keyElement] || @""]);

    if (rowKey.length > 0 && seen.hasOwnProperty(rowKey))
        return [self rowsOfRepeat:repeat read:rows index:index + 1 seen:seen found:found completion:completion];

    seen[rowKey] = YES;
    [self ownReadsOf:repeat key:rowKey instance:each completion:function(instance, error)
    {
        if (instance == nil)
            return completion(nil, error);

        found.push(instance);
        [self rowsOfRepeat:repeat read:rows index:index + 1 seen:seen found:found completion:completion];
    }];
}

/* completion(keys, error). */
- (void)choicesNamed:(CPString)name form:(ORMForm)form values:(CPDictionary)values completion:(Function)completion
{
    var error = nil,
        request = [form choicesRequestNamed:name values:values model:_model error:@ref(error)];

    if (request == nil)
        return completion(nil, error);

    var keyName = [[form elementNamed:name] keyName];

    [self rowsOf:request completion:function(rows, objects, rowsError)
    {
        completion(rows != nil ? [self keysOfRows:rows keyName:keyName] : nil, rowsError);
    }];
}

/* completion(key, error): "" where none is found, or nothing entered. */
- (void)identifiedKeyNamed:(CPString)name form:(ORMForm)form values:(CPDictionary)values completion:(Function)completion
{
    var none = YES,
        elements = [form elementsIdentifying:name];

    for (var i = 0; i < elements.length; i++)
        none = none && ORMFormTextOf([values objectForKey:elements[i]]).length === 0;

    if (none)
        return completion(@"", nil);

    var error = nil,
        request = [form identifyRequestNamed:name values:values model:_model error:@ref(error)];

    if (request == nil)
        return completion(nil, error);

    var keyName = [[form elementNamed:name] keyName];

    [self rowsOf:request completion:function(rows, objects, rowsError)
    {
        completion(rows != nil ? ORMFormJSONText(rows.length > 0 ? rows[0][0] : nil, keyName) : nil, rowsError);
    }];
}

/* The service's values are as read: nothing more is shown through a
   reference until the form is read again. */
- (void)throughValuesOf:(CPDictionary)values form:(ORMForm)form completion:(Function)completion
{
    completion(@{});
}

#pragma mark Saving

/* completion(keys, errors, error): each anchor's errors after its prefix. */
- (void)saveForms:(CPArray)forms instances:(CPArray)instances originals:(CPArray)originals etags:(CPArray)etags
         prefixes:(CPArray)prefixes completion:(Function)completion
{
    var values = [],
        finding = [];

    for (var i = 0; i < forms.length && i < instances.length; i++)
    {
        values.push([instances[i] mutableCopy]);

        var names = [forms[i] identifiedNames];

        for (var n = 0; n < names.length; n++)
            finding.push([i, names[n]]);
    }

    /* What values entered find, asked of the service first; none found,
       refused at the first of them. */
    var unfound = @{};

    [self identify:finding index:0 forms:forms values:values prefixes:prefixes unfound:unfound completion:function(error)
    {
        if (error != nil)
            completion(nil, nil, error);
        else if ([unfound count] > 0)
            completion(nil, unfound, nil);
        else if (forms.length === 1)
            [self saveForm:forms[0] values:values[0] original:[originals firstObject] etag:[etags firstObject] prefix:prefixes[0] || @""
                completion:completion];
        else
            [self saveAnchors:forms values:values originals:originals etags:etags prefixes:prefixes completion:completion];
    }];
}

/* Each reference found by values entered, from the one at the index on
   ([the form's index, the reference's name]), its key put in the form's
   values; those none is found for, said in unfound, after their form's
   prefix. completion(error). */
- (void)identify:(CPArray)finding index:(int)index forms:(CPArray)forms values:(CPArray)values prefixes:(CPArray)prefixes
         unfound:(CPDictionary)unfound completion:(Function)completion
{
    if (index === finding.length)
        return completion(nil);

    var i = finding[index][0],
        name = finding[index][1],
        form = forms[i],
        formValues = values[i];

    [self identifiedKeyNamed:name form:form values:formValues completion:function(key, error)
    {
        if (key == nil)
            return completion(error);

        [formValues setObject:key forKey:name];

        var first = [[form elementsIdentifying:name] firstObject];

        if (key.length === 0 && first != nil && ORMFormTextOf([formValues objectForKey:first]).length > 0)
            [unfound setObject:[form unfoundMessageNamed:name] forKey:(prefixes[i] || @"") + first];

        [self identify:finding index:index + 1 forms:forms values:values prefixes:prefixes unfound:unfound completion:completion];
    }];
}

/* The HTTP request of a save: JSON both ways. */
- (CPURLRequest)HTTPRequestOf:(ORMFormRequest)save
{
    var http = [CPURLRequest requestWithURL:[CPURL URLWithString:[save path] relativeToURL:_serviceRoot]],
        headers = [save headers],
        names = [headers allKeys];

    [http setHTTPMethod:[save method]];
    [http setHTTPBody:[save bodyData]];

    for (var i = 0; i < names.length; i++)
        [http setValue:[headers objectForKey:names[i]] forHTTPHeaderField:names[i]];

    [http setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [http setValue:@"return=representation" forHTTPHeaderField:@"Prefer"];

    return http;
}

/* One anchor: submitted to the form's action, or saved by a POST of a new
   object or a PATCH of what changed; refused, by its elements after the
   prefix. */
- (void)saveForm:(ORMForm)form values:(CPDictionary)values original:(id)original etag:(id)etag prefix:(CPString)prefix
      completion:(Function)completion
{
    var error = nil,
        save = [form action] != nil
            ? [form actionRequestFor:values model:_model error:@ref(error)]
            : [form saveRequestFor:values original:original !== [CPNull null] ? original : nil etag:etag !== [CPNull null] ? etag : nil
                             model:_model error:@ref(error)];

    if (save == nil)
        return completion(nil, nil, error);

    [self send:[self HTTPRequestOf:save] completion:function(exchange)
    {
        [self saved:exchange form:form values:values prefix:prefix completion:completion];
    }];
}

- (void)saved:(ODataExchange)exchange form:(ORMForm)form values:(CPDictionary)values prefix:(CPString)prefix
   completion:(Function)completion
{
    var status = ORMFormStatusOf(exchange);

    if ([exchange error] != nil || status === 0)
        return completion(nil, nil, [exchange error] || ORMFormServiceError(@"The service did not answer."));

    if (status >= 400)
    {
        var errors = [form elementErrorsOfResponse:[exchange data] || @"" model:_model];

        return completion(nil, ORMFormErrorsAfter(prefix, [errors count] > 0 ? errors : @{ @"": @"The service refused it (" + status + @")." }),
                          nil);
    }

    var key = [values objectForKey:[form keyElement]],
        answer = ORMFormJSONOf([exchange data]);

    if ([form action] != nil)
    {
        /* The action's answer: the key of what it did, else the anchor's. */
        var value = ORMFormIsServiceObject(answer) ? answer.value : nil;

        key = typeof value === "string" || typeof value === "number" ? String(value) : key;
    }
    else if (ORMFormTextOf(key).length === 0 && answer != nil)
        key = ORMFormJSONText(answer, [form keyElement]);

    completion([ORMFormTextOf(key)], nil, nil);
}

/* Every anchor saved as one: a $batch of one change set, each anchor's
   request in it; refused, by each one's elements. */
- (void)saveAnchors:(CPArray)forms values:(CPArray)values originals:(CPArray)originals etags:(CPArray)etags prefixes:(CPArray)prefixes
         completion:(Function)completion
{
    var requests = [];

    for (var i = 0; i < forms.length; i++)
    {
        var original = i < [originals count] ? originals[i] : nil,
            etag = i < [etags count] ? etags[i] : nil,
            error = nil,
            request = [forms[i] saveRequestFor:values[i] original:original !== [CPNull null] ? original : nil
                                          etag:etag !== [CPNull null] ? etag : nil model:_model error:@ref(error)];

        if (request == nil)
            return completion(nil, nil, error);

        var headers = {},
            names = [[request headers] allKeys];

        for (var n = 0; n < names.length; n++)
            headers[names[n]] = [[request headers] objectForKey:names[n]];

        requests.push({ id: String(i + 1), atomicityGroup: "anchors", method: [request method], url: [request path], headers: headers,
                        body: [request body] });
    }

    var http = [CPURLRequest requestWithURL:[CPURL URLWithString:@"$batch" relativeToURL:_serviceRoot]];

    [http setHTTPMethod:@"POST"];
    [http setHTTPBody:OISJSONText({ requests: requests })];
    [http setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [http setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [self send:http completion:function(exchange)
    {
        [self anchors:forms values:values prefixes:prefixes saved:exchange completion:completion];
    }];
}

/* What the $batch's answer says of each anchor: its key, or what it was
   refused for. */
- (void)anchors:(CPArray)forms values:(CPArray)values prefixes:(CPArray)prefixes saved:(ODataExchange)exchange completion:(Function)completion
{
    var status = ORMFormStatusOf(exchange),
        answer = ORMFormJSONOf([exchange data]),
        responses = ORMFormIsServiceObject(answer) && Array.isArray(answer.responses) ? answer.responses : nil;

    if ([exchange error] != nil || status === 0 || (status >= 400 && responses == nil))
    {
        if (status >= 400)
            return completion(nil, ORMFormErrorsAfter(prefixes[0], [forms[0] elementErrorsOfResponse:[exchange data] || @"" model:_model]), nil);

        return completion(nil, nil, [exchange error] || ORMFormServiceError(@"The service did not answer."));
    }

    var errors = @{},
        keys = [];

    for (var i = 0; i < forms.length; i++)
    {
        var form = forms[i],
            response = nil;

        for (var r = 0; r < (responses || []).length; r++)
            if (ORMFormIsServiceObject(responses[r]) && String(responses[r].id) === String(i + 1))
                response = responses[r];

        var code = response != nil ? Number(response.status) || 0 : 0,
            body = response != nil ? response.body : nil;

        if (code >= 400 || response == nil)
        {
            var said = body != nil ? [form elementErrorsOfResponse:OISJSONText(body) model:_model] : @{ @"": @"The service refused it." };

            [errors addEntriesFromDictionary:ORMFormErrorsAfter(prefixes[i], said)];

            keys.push(@"");
            continue;
        }

        var key = [values[i] objectForKey:[form keyElement]];

        if (ORMFormTextOf(key).length === 0 && body != nil)
            key = ORMFormJSONText(body, [form keyElement]);

        keys.push(ORMFormTextOf(key));
    }

    completion([errors count] > 0 ? nil : keys, [errors count] > 0 ? errors : nil, nil);
}

@end
