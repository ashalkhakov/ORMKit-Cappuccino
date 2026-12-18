/*
 * ORMForm+Service.j
 * ORMKit for Cappuccino
 *
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A form against the model's OData service (ORMKit's docs/FORMS.md, In
// and out): its read, choices and references found as ORMQueryOData
// requests, and its save as an ORMFormRequest, which the host sends; what
// the service refuses, by element. Every name is the service's.
//
// PORT: a request's body is a JSON object (JavaScript's, a decimal a
// CPDecimalNumber), written by -bodyData as the service is sent it; an
// answer's is a JSON text.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import <CoreData/CPUUID.j>
@import <ODataKit/ODataPropertyMapper.j>
@import <ODataKit/ODataValue.j>
@import "ORMForm.j"
@import "ORMQueryOData.j"

/* Whether the value is a JSON object: not an array, nor a Cappuccino
   object. */
var ORMFormIsJSONObject = function(value)
{
    return value != nil && typeof value === "object" && !Array.isArray(value) && value.isa === undefined;
};

/* What saves the form: the method, the path under the service root, the
   headers and the JSON body. */
@implementation ORMFormRequest : CPObject
{
    /* "POST" for a new object, "PATCH" for one changed. */
    CPString     _method  @accessors(property=method);
    /* "FillUps", "FillUps(42)". */
    CPString     _path    @accessors(property=path);
    CPDictionary _headers @accessors(property=headers);
    Object       _body    @accessors(property=body);
}

/* The body as the service is sent it: written by ODataKit's OISJSONText(),
   which writes a decimal's digits. */
- (CPString)bodyData
{
    return OISJSONText(_body || {});
}

@end

@implementation ORMForm (ORMService)

/* The read of the key as requests to the model's service, and a choices
   plan's; their rows go through -instanceOfRow: and the choice's key. */
- (ORMQueryOData)readRequestForKey:(CPString)key model:(CPManagedObjectModel)model error:(@ref)error
{
    var plan = [[self readPlan] planBinding:[CPDictionary dictionaryWithObject:key || @"" forKey:[self keyElement] || @""] error:error];

    return plan != nil ? [ORMQueryOData requestForPlan:plan model:model error:error] : nil;
}

/* A repeat's rows linked to the object of the key, as a request. */
- (ORMQueryOData)rowsRequestOfRepeat:(CPString)name linkedTo:(CPString)key model:(CPManagedObjectModel)model error:(@ref)error
{
    var repeat = [self repeatNamed:name],
        plan = [[repeat readPlan] planBinding:[CPDictionary dictionaryWithObject:key || @"" forKey:[repeat linkElement] || @""] error:error];

    return plan != nil ? [ORMQueryOData requestForPlan:plan model:model error:error] : nil;
}

- (ORMQueryOData)identifyRequestNamed:(CPString)name values:(CPDictionary)values model:(CPManagedObjectModel)model error:(@ref)error
{
    var plan = [self identifyPlanNamed:name values:values error:error];

    return plan != nil ? [ORMQueryOData requestForPlan:plan model:model error:error] : nil;
}

- (ORMQueryOData)choicesRequestNamed:(CPString)name values:(CPDictionary)values model:(CPManagedObjectModel)model error:(@ref)error
{
    var plan = [self choicesPlanNamed:name values:values error:error];

    return plan != nil ? [ORMQueryOData requestForPlan:plan model:model error:error] : nil;
}

/* What saves the instance: a POST of each element written that has a
   value, where it has no key or no original; else a PATCH of those that
   differ from the original, with the ETag read (If-Match). A reference is
   bound ("Vehicle@odata.bind": "Vehicles(7)"); names are the service's.
   An owned object's are nested in it, and a repeat's rows under its
   navigation property: all of them in a POST (a deep insert, each new one
   given a key where the key is a UUID or text), in a PATCH a delta of
   those added or changed and those taken away ("@removed", reason
   "deleted"). nil, and why, where a value is not of its type. */
- (ORMFormRequest)saveRequestFor:(CPDictionary)instance original:(CPDictionary)original etag:(CPString)etag
                           model:(CPManagedObjectModel)model error:(@ref)error
{
    var entity = [[model entitiesByName] objectForKey:[self entityName]];

    if (entity == nil)
    {
        if (error)
            @deref(error) = ORMFormError(@"The model has no " + [self entityName] + @".");

        return nil;
    }

    var save = [[ORMFormSave alloc] initWithForm:self instance:instance original:original model:model entity:entity],
        body = [save body];

    if (body == nil)
    {
        if (error)
            @deref(error) = [save error];

        return nil;
    }

    var request = [[ORMFormRequest alloc] init],
        set = [[save mapper] entitySetForEntity:entity],
        headers = [CPMutableDictionary dictionaryWithObject:@"application/json" forKey:@"Content-Type"];

    [request setMethod:[save isNew] ? @"POST" : @"PATCH"];
    [request setPath:[save isNew] ? set : set + @"(" + [[save coder] literalForValue:[save key] attribute:[save keyAttribute]] + @")"];

    if (![save isNew] && etag != nil && etag !== [CPNull null] && etag.length > 0)
        [headers setObject:etag forKey:@"If-Match"];

    [request setHeaders:headers];
    [request setBody:body];

    return request;
}

/* What submits the instance to the form's action: a POST of the action
   (unbound, "ReceiveGoods"), its one parameter the anchor's entity named
   so ("PurchaseOrder"), as a POST of a new one would send it, its key, its
   owned objects and rows within. nil, and why, for a form with no action
   or a value not of its type. */
- (ORMFormRequest)actionRequestFor:(CPDictionary)instance model:(CPManagedObjectModel)model error:(@ref)error
{
    if ([self action] == nil)
    {
        if (error)
            @deref(error) = ORMFormError(([self name] || @"The form") + @" is submitted to no action.");

        return nil;
    }

    var whole = [self saveRequestFor:instance original:nil etag:nil model:model error:error];

    if (whole == nil)
        return nil;

    var request = [[ORMFormRequest alloc] init],
        body = {};

    body[[self entityName]] = [whole body];
    [request setMethod:@"POST"];
    [request setPath:[self action]];
    [request setHeaders:@{ @"Content-Type": @"application/json" }];
    [request setBody:body];

    return request;
}

/* A repeat's rows as the service is sent them: in a deep insert, each; in
   a deep update's delta, each new one (given a key where the key is a UUID
   or text), each changed one with its key and what differs, and each the
   rows no longer have, removed as deleted. */
- (CPArray)rowBodiesOf:(CPArray)rows was:(CPArray)was model:(CPManagedObjectModel)model new:(BOOL)allNew error:(@ref)error
{
    var entity = [[model entitiesByName] objectForKey:[self entityName]],
        keyAttribute = [[entity attributesByName] objectForKey:[self keyElement] || @""],
        mapper = [[ODataPropertyMapper alloc] init],
        coder = [mapper values] || [[ODataValueCoder alloc] init],
        keyName = [self keyElement] || @"",
        before = {},
        order = [],
        sent = [],
        kept = {};

    for (var i = 0; i < was.length; i++)
    {
        var key = ORMFormTextOf([was[i] objectForKey:keyName]);

        if (key.length > 0)
        {
            if (!before.hasOwnProperty(key))
                order.push(key);

            before[key] = was[i];
        }
    }

    for (var i = 0; i < rows.length; i++)
    {
        var row = [rows[i] mutableCopy],
            key = ORMFormTextOf([row objectForKey:keyName]),
            original = key.length > 0 && !allNew && before.hasOwnProperty(key) ? before[key] : nil,
            type = [keyAttribute attributeType];

        if (key.length === 0 && (type === CPUUIDAttributeType || type === CPStringAttributeType))
            [row setObject:[[CPUUID UUID] UUIDString] forKey:[self keyElement]];

        if (original != nil)
            kept[key] = YES;

        var request = [self saveRequestFor:row original:original etag:nil model:model error:error];

        if (request == nil)
            return nil;

        var body = Object.assign({}, [request body]);

        if (original != nil)
        {
            /* Changed: named by its key; unchanged, not sent. */
            if (Object.keys(body).length === 0)
                continue;

            var problem = nil,
                typed = ORMFormValue(key, keyAttribute, @ref(problem));

            if (typed != nil)
                body[[mapper propertyForAttribute:keyAttribute]] = [coder JSONForCoreDataValue:typed attribute:keyAttribute];
        }

        sent.push(body);
    }

    for (var i = 0; i < order.length; i++)
    {
        var key = order[i];

        if (kept.hasOwnProperty(key))
            continue;

        var problem = nil,
            typed = ORMFormValue(key, keyAttribute, @ref(problem)),
            literal = typed != nil ? [coder literalForValue:typed attribute:keyAttribute] : key;

        sent.push({ "@removed": { reason: "deleted" }, "@id": [mapper entitySetForEntity:entity] + @"(" + literal + @")" });
    }

    return sent;
}

/* What the service's error body (JSON text) says of each element: a
   detail's or the error's target, a property's name on the wire, by its
   element; the rest under "". */
- (CPDictionary)elementErrorsOfResponse:(CPString)body model:(CPManagedObjectModel)model
{
    var json = nil;

    try
    {
        json = body != nil && body.length > 0 ? JSON.parse(body) : nil;
    }
    catch (e)
    {
        json = nil;
    }

    var error = ORMFormIsJSONObject(json) ? json.error : nil;

    if (!ORMFormIsJSONObject(error))
        return @{ @"": @"The service refused the form." };

    var entity = [[model entitiesByName] objectForKey:[self entityName]],
        mapper = [[ODataPropertyMapper alloc] init],
        errors = @{},
        details = Array.isArray(error.details) ? error.details : [],
        /* The error's own message, where no detail names a target. */
        each = details.length > 0 ? details : [error];

    for (var i = 0; i < each.length; i++)
    {
        var one = each[i];

        if (!ORMFormIsJSONObject(one))
            continue;

        var target = typeof one.target === "string" ? one.target : nil,
            wire = target != nil ? target.split("/")[0] : nil,
            property = wire != nil && entity != nil ? [mapper propertyForWireName:wire entity:entity] : nil,
            name = property != nil && [self elementNamed:[property name]] != nil ? [property name] : @"",
            message = typeof one.message === "string" ? one.message : @"",
            said = [errors objectForKey:name];

        [errors setObject:said != nil ? said + @" " + message : message forKey:name];
    }

    return errors;
}

@end

/* A value of the instance as its text: "" for none. */
function ORMFormTextOf(value)
{
    if (value == nil || value === [CPNull null])
        return @"";

    return typeof value === "string" ? value : [value description];
}

/* One save's body being made (-saveRequestFor:...): the anchor's own, an
   owned object's nested in it, a repeat's rows under its navigation
   property. Knows the form, the instance and the original, the entity
   saved and its subtype, the bodies by group; decides whether the object
   is new and what of each element is sent. */
@implementation ORMFormSave : CPObject
{
    ORMForm              _form;
    CPDictionary         _instance;
    CPDictionary         _original;
    CPManagedObjectModel _model;
    CPEntityDescription  _entity;
    /* Of the subtype chosen (a Trip among the events), else the anchor's. */
    CPEntityDescription  _objectEntity;
    ORMFormElement       _kind;
    ODataPropertyMapper  _mapper       @accessors(readonly, getter=mapper);
    ODataValueCoder      _coder        @accessors(readonly, getter=coder);
    BOOL                 _isNew        @accessors(readonly, getter=isNew);
    CPAttributeDescription _keyAttribute @accessors(readonly, getter=keyAttribute);
    id                   _key          @accessors(readonly, getter=key);
    /* Each group's body and entity, by its name ("" the anchor's). */
    Object               _bodies;
    Object               _entities;
    /* Why the body is not made. */
    CPString             _problem;
    CPError              _error        @accessors(readonly, getter=error);
}

- (id)initWithForm:(ORMForm)form instance:(CPDictionary)instance original:(CPDictionary)original
             model:(CPManagedObjectModel)model entity:(CPEntityDescription)entity
{
    if (self = [super init])
    {
        _form = form;
        _instance = instance;
        _original = original === [CPNull null] ? nil : original;
        _model = model;
        _entity = entity;
        _mapper = [[ODataPropertyMapper alloc] init];
        _coder = [_mapper values] || [[ODataValueCoder alloc] init];

        var keyText = ORMFormTextOf([instance objectForKey:[form keyElement] || @""]),
            problem = nil;

        _isNew = _original == nil || keyText.length === 0;
        _keyAttribute = [[entity attributesByName] objectForKey:[form keyElement] || @""];
        _key = ORMFormValue(keyText, _keyAttribute, @ref(problem));

        /* A new object with no key: one made here where the key is a UUID
           or text (the service makes only whole numbers), read back from
           the service's answer. */
        if (_isNew && _key == nil && keyText.length === 0)
            _key = ORMFormMadeKey(_keyAttribute);
    }

    return self;
}

/* The body: nil where a value is not of its type (-error says why). */
- (Object)body
{
    var body = {};

    if (_isNew && _key != nil)
        body[[_mapper propertyForAttribute:_keyAttribute]] = [_coder JSONForCoreDataValue:_key attribute:_keyAttribute];

    _kind = [_form subtypeElement];

    var chosen = _kind != nil ? ORMFormTextOf([_instance objectForKey:[_kind name]]) : @"",
        subentity = chosen.length > 0 ? [[_model entitiesByName] objectForKey:chosen] : nil;

    _objectEntity = subentity != nil && [subentity isKindOfEntity:_entity] ? subentity : _entity;

    /* One type of several in its set (a FillUp among the Records): named,
       so that the service knows whose properties these are. */
    if ([_mapper entityIsDerivedInItsSet:_objectEntity])
        body["@odata.type"] = @"#" + [_mapper qualifiedTypeForEntity:_objectEntity];

    _bodies = { "": body };
    _entities = { "": _objectEntity };
    [self addGroups];

    var elements = [_form elements];

    for (var i = 0; i < elements.length && _problem == nil; i++)
        [self add:elements[i]];

    var repeats = [_form repeatNames];

    for (var i = 0; i < repeats.length && _problem == nil; i++)
        if (![self addRepeat:repeats[i]])
            return nil;

    [self nestGroups];

    if (_problem != nil)
    {
        _error = ORMFormError(_problem);

        return nil;
    }

    return body;
}

/* The path above a group's last step, as a group's name ("" the anchor). */
var ORMFormGroupAbove = function(path)
{
    return path.length > 1 ? path.slice(0, path.length - 1).join("/") : @"";
};

/* An owned object's body, outer ones first, each where anything of it is
   sent. */
- (void)addGroups
{
    var groups = [_form groups];

    for (var i = 0; i < groups.length; i++)
    {
        var path = [groups[i] objectForKey:@"path"] || [],
            name = [groups[i] objectForKey:@"name"],
            above = _entities[ORMFormGroupAbove(path)],
            relationship = above != nil ? [[above relationshipsByName] objectForKey:path[path.length - 1]] : nil;

        if (relationship != nil && name != nil)
        {
            _bodies[name] = {};
            _entities[name] = [relationship destinationEntity];
        }
    }
}

/* Inner ones into outer ones, the innermost first. */
- (void)nestGroups
{
    var groups = [_form groups];

    for (var i = groups.length - 1; i >= 0; i--)
    {
        var name = [groups[i] objectForKey:@"name"],
            path = [groups[i] objectForKey:@"path"] || [],
            aboveName = ORMFormGroupAbove(path),
            inner = name != nil ? _bodies[name] : nil,
            above = _entities[aboveName],
            relationship = above != nil ? [[above relationshipsByName] objectForKey:path[path.length - 1]] : nil;

        if (inner != nil && Object.keys(inner).length > 0 && relationship != nil && _bodies[aboveName] != nil)
            _bodies[aboveName][[_mapper propertyForRelationship:relationship]] = inner;
    }
}

/* Whether the element is sent: written, of the object's entity, and new
   with a value or changed (an emptied one as null). */
- (BOOL)sends:(ORMFormElement)element text:(CPString)text
{
    var part = [element subtype] != nil ? [[_model entitiesByName] objectForKey:[element subtype]] : nil;

    if (![element written] || element === _kind || ([element subtype] != nil && (part == nil || ![_objectEntity isKindOfEntity:part])))
        return NO;

    return _isNew ? text.length > 0 : text !== ORMFormTextOf([_original objectForKey:[element name]]);
}

- (void)add:(ORMFormElement)element
{
    var text = ORMFormTextOf([_instance objectForKey:[element name]]);

    if (![self sends:element text:text])
        return;

    var group = [element group] || @"",
        into = _bodies[group],
        of = _entities[group],
        path = [element path] || [],
        property = path.length > 0 ? path[path.length - 1] : [element name];

    if (into == nil)
        _problem = [_form entityName] + @" has no " + [element group] + @".";
    else if ([element many])
        [self addChoices:element text:text into:into of:of property:property];
    else if ([element kind] === @"reference")
        [self addReference:element text:text into:into of:of property:property];
    else
        [self addValue:element text:text into:into of:of property:property];
}

/* The path of the object of the key: "Vehicles(7)". */
- (CPString)pathOf:(CPString)key entity:(CPEntityDescription)destination keyAttribute:(CPAttributeDescription)keyAttribute problem:(@ref)problem
{
    var typed = ORMFormValue(key, keyAttribute, problem);

    if (@deref(problem) != nil)
        return nil;

    return [_mapper entitySetForEntity:destination] + @"(" + [_coder literalForValue:typed attribute:keyAttribute] + @")";
}

/* A set of choices: new, each object bound; changed, a delta of those
   picked and those no longer. */
- (void)addChoices:(ORMFormElement)element text:(CPString)text into:(Object)into of:(CPEntityDescription)of property:(CPString)property
{
    var relationship = [[of relationshipsByName] objectForKey:property],
        destination = [relationship destinationEntity],
        destinationKey = [[destination attributesByName] objectForKey:[element keyName] || @""];

    if (relationship == nil || ![relationship isToMany])
    {
        _problem = [of name] + @" has no " + property + @".";

        return;
    }

    var now = ORMFormKeysOf(text),
        had = _isNew ? [] : ORMFormKeysOf(ORMFormTextOf([_original objectForKey:[element name]])),
        keys = now.concat(had),
        bound = [],
        delta = [];

    for (var i = 0; i < keys.length; i++)
    {
        var problem = nil,
            path = [self pathOf:keys[i] entity:destination keyAttribute:destinationKey problem:@ref(problem)];

        if (problem != nil)
        {
            _problem = problem;

            return;
        }

        var picked = now.indexOf(keys[i]) !== -1,
            was = had.indexOf(keys[i]) !== -1;

        if (_isNew && picked)
            bound.push(path);
        else if (picked && !was)
            delta.push({ "@id": path });
        else if (!picked && was)
            delta.push({ "@removed": { reason: "changed" }, "@id": path });
    }

    var wire = [_mapper propertyForRelationship:relationship];

    if (_isNew)
        into[wire + @"@odata.bind"] = bound;
    else if (delta.length > 0)
        into[wire + @"@delta"] = delta;
}

- (void)addReference:(ORMFormElement)element text:(CPString)text into:(Object)into of:(CPEntityDescription)of property:(CPString)property
{
    var relationship = [[of relationshipsByName] objectForKey:property],
        destination = [relationship destinationEntity],
        destinationKey = [[destination attributesByName] objectForKey:[element keyName] || @""],
        problem = nil,
        typed = ORMFormValue(text, destinationKey, @ref(problem));

    if (relationship == nil || problem != nil)
    {
        _problem = problem || [of name] + @" has no " + property + @".";

        return;
    }

    into[[_mapper propertyForRelationship:relationship] + @"@odata.bind"] = typed != nil
        ? [_mapper entitySetForEntity:destination] + @"(" + [_coder literalForValue:typed attribute:destinationKey] + @")"
        : null;
}

- (void)addValue:(ORMFormElement)element text:(CPString)text into:(Object)into of:(CPEntityDescription)of property:(CPString)property
{
    var attribute = [[of attributesByName] objectForKey:property],
        problem = nil,
        typed = ORMFormValue(text, attribute, @ref(problem));

    if (attribute == nil || problem != nil)
    {
        _problem = problem || [of name] + @" has no " + property + @".";

        return;
    }

    var json = typed != nil ? [_coder JSONForCoreDataValue:typed attribute:attribute] : null;

    into[[_mapper propertyForAttribute:attribute]] = json === [CPNull null] ? null : json;
}

/* A repeat's rows under its navigation property, in the body of what they
   are of (the anchor, an owned object): NO where a row's body is not made
   (-error says why). */
- (BOOL)addRepeat:(CPString)name
{
    var repeat = [_form repeatNamed:name],
        rows = [_instance objectForKey:name],
        part = [repeat subtype] != nil ? [[_model entitiesByName] objectForKey:[repeat subtype]] : nil;

    if ([repeat isList] || !Array.isArray(rows) || ([repeat subtype] != nil && (part == nil || ![_objectEntity isKindOfEntity:part])))
        return YES;

    var within = [repeat sourceGroup] || @"",
        steps = name.split("/"),
        of = _entities[within],
        relationship = of != nil ? [[of relationshipsByName] objectForKey:steps[steps.length - 1]] : nil,
        into = _bodies[within];

    if (relationship == nil || into == nil)
    {
        _problem = [_form entityName] + @" has no " + name + @".";

        return YES;
    }

    var had = _original != nil ? [_original objectForKey:name] : nil,
        was = _isNew || !Array.isArray(had) ? [] : had,
        error = nil,
        sent = [repeat rowBodiesOf:rows was:was model:_model new:_isNew error:@ref(error)];

    if (sent == nil)
    {
        _error = error;

        return NO;
    }

    var wire = [_mapper propertyForRelationship:relationship];

    if (_isNew)
        into[wire] = sent;
    else if (sent.length > 0)
        into[wire + @"@delta"] = sent;

    return YES;
}

@end
