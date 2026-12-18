/*
 * ORMFormSession.j
 * ORMKit for Cappuccino
 *
 * Translated from ORMKit's ORMRuntime/ORMFormSession.m: its asynchronous
 * half, a page being unable to wait.
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A form being filled in (docs/FORMS.md, In and out), whatever shows it: a
// view of the app's own, its controls bound to its values. Opened with the
// form's inputs, it holds the values by element, as the form's table names
// them; offers each reference's choices for the values as they are; and
// saves, through its source. A save refused says why by element, to be
// shown at the controls of each, and "" for the form's own; a save done
// gives its result, the object's key.
//
//   var session = [[ORMFormSession alloc] initWithForm:[ORMForm formNamed:@"RecordFillUp" error:nil]
//                                                given:@{ @"vehicle": vehicleKey }];
//   [session useSource:source];
//   [session openWithCompletion:function(error) { ... }];
//   [session setValue:@"12345" forElement:@"mileageQuantity" completion:function() { ... }];
//   [session choicesNamed:@"driver" completion:function(keys, error) { ... }];
//   [session saveWithCompletion:function(saved, error) { if (!saved) ... [session errors] ... }];
//
// It coordinates, and holds only the values: what is read, chosen, found
// and saved is its source's (ORMFormSource), each answer in a completion,
// once: at once where the source has it, later where it is sent for.
//
// ORMFormSource, the protocol a source answers (the values are the
// instance's, ORMForm.j: each element's text by its name, a repeat's its
// rows):
//
//   - readKey:form:completion:                completion(instance, etag, error)
//         The object of the key as the form reads it, and its version
//         where the source keeps one (the service's ETag); nil, and why,
//         where there is none or it cannot be read.
//   - choicesNamed:form:values:completion:    completion(keys, error)
//         A reference's choices for the values: their keys, in order.
//   - identifiedKeyNamed:form:values:completion:   completion(key, error)
//         The key of the object the values entered find: "" where none has
//         them, or none is entered; nil, and why, where it cannot be read.
//   - throughValuesOf:form:completion:        completion(through)
//         What is shown through the references (an order's supplier's
//         name), as their objects have it now.
//   - saveForms:instances:originals:etags:prefixes:completion:   completion(keys, errors, error)
//         The anchors' values saved as one, the form's own first (several
//         sessions' together): each one's key, in order. Where the save is
//         refused, what each was refused for, by its elements, each
//         anchor's with its prefix before them (a session's own: "" for
//         the form, "NewSupplier/" for a part,
//         "NewSupplier/contact/contactName"), the prefix alone for what is
//         of no element; where it could not be sent, why. Each original is
//         the values as last read (CPNull for a new one), each etag their
//         version (CPNull for none).

@import <Foundation/Foundation.j>
@import "ORMForm.j"
@import "ORMFormService.j"

var ORMFormSessionError = function(text)
{
    return [CPError errorWithDomain:ORMFormErrorDomain code:2 userInfo:@{ CPLocalizedDescriptionKey: text }];
};

@implementation ORMFormSession : CPObject
{
    ORMForm      _form          @accessors(readonly, getter=form);
    /* The form's inputs, as it was opened with them. */
    CPDictionary _given         @accessors(readonly, getter=given);
    /* Where the form is read and saved. */
    id           _source        @accessors(readonly, getter=source);
    /* The object the form edits, by its key; nil for a new one. */
    CPString     _key           @accessors(property=key);
    /* Submitted, not saved: what a process's task is done with. Given, a
       save hands the values to it instead of writing them:
       function(values, made) answers what it refuses by element ("" for
       the form's own; a row's "lines[1].quantity"), none when done, and
       what it made, by its key (@deref(made) = key). */
    Function     _submitting    @accessors(property=submitting);
    /* What the last save refused, by element, "" for what is of none. */
    CPDictionary _errors        @accessors(readonly, getter=errors);
    /* What the last save saved: the object's key; nil before one is
       done. */
    CPString     _savedKey      @accessors(readonly, getter=savedKey);

    CPDictionary _values;
    /* The object as last read, to change no more of it than was changed,
       and its version (If-Match), where the source keeps one. */
    CPDictionary _original;
    CPString     _etag;
    /* Each other anchor's, by its form's name. */
    CPDictionary _partValues;
    CPDictionary _partKeys;
    CPDictionary _partOriginals;
    CPDictionary _partEtags;
    CPDictionary _partSavedKeys;
}

- (id)initWithForm:(ORMForm)form given:(CPDictionary)given
{
    if (self = [super init])
    {
        _form = form;
        _given = given != nil ? [given copy] : @{};
        _values = [CPMutableDictionary dictionaryWithDictionary:[form instanceGiven:_given]];
        _errors = @{};
        _partValues = @{};
        _partKeys = @{};
        _partOriginals = @{};
        _partEtags = @{};
        _partSavedKeys = @{};

        var parts = [form parts];

        for (var i = 0; i < parts.length; i++)
            [_partValues setObject:[CPMutableDictionary dictionaryWithDictionary:[parts[i] instanceGiven:_given]]
                            forKey:[self nameOf:parts[i]]];
    }

    return self;
}

- (CPString)nameOf:(ORMForm)part
{
    return [part name] != nil ? [part name] : @"";
}

- (void)useSource:(id)source
{
    _source = source;
}

/* Against the service at the root (an ORMFormService), its names the
   model's, its requests sent by the transport (nil: XMLHttpRequest).
   Not -useContext:saving: (ORMFormStore, the app's own store): not here. */
- (void)useServiceRoot:(CPURL)root model:(CPManagedObjectModel)model transport:(id)transport
{
    _source = [[ORMFormService alloc] initWithServiceRoot:root model:model transport:transport];
}

#pragma mark The values

/* The values, by element: each element's text, as the form's table has it
   (xsd's lexical forms: "2026-11-10T08:30:00Z", "true", "40.5"). */
- (CPDictionary)values
{
    return [_values copy];
}

- (CPString)valueForElement:(CPString)name
{
    var value = [_values objectForKey:name];

    return value != nil ? value : @"";
}

/* A reference set, what is shown through it (an order's supplier's name)
   is read again from its object; a value that finds a reference's object
   (an order's customer, by email) finds it first. */
- (void)setValue:(CPString)value forElement:(CPString)name completion:(Function)completion
{
    [_values setObject:value != nil ? value : @"" forKey:name];

    var element = [_form elementNamed:name],
        identifies = [element identifies],
        through = [element kind] === @"reference" || identifies != nil;

    if (identifies == nil)
    {
        [self readThrough:through completion:completion];
        return;
    }

    var session = self;

    [_source identifiedKeyNamed:identifies form:_form values:[_values copy] completion:function(key, error)
    {
        [session takeIdentified:key of:identifies through:through completion:completion];
    }];
}

- (void)takeIdentified:(CPString)key of:(CPString)name through:(BOOL)through completion:(Function)completion
{
    [_values setObject:key != nil ? key : @"" forKey:name];
    [self readThrough:through completion:completion];
}

/* What is shown through the references, as their objects have it now,
   where asked; then the completion. */
- (void)readThrough:(BOOL)asked completion:(Function)completion
{
    if (!asked)
    {
        completion();
        return;
    }

    var session = self;

    [_source throughValuesOf:[_values copy] form:_form completion:function(through)
    {
        [session takeThrough:through];
        completion();
    }];
}

- (void)takeThrough:(CPDictionary)through
{
    if (through != nil)
        [_values addEntriesFromDictionary:through];
}

/* All of them, as a view has them after its own edits. */
- (void)setValues:(CPDictionary)values
{
    _values = values != nil ? [CPMutableDictionary dictionaryWithDictionary:values] : @{};
}

#pragma mark Opening

/* The values read: the object of the key, or a new one's, its inputs in
   it; the completion given why where it cannot be read, else nil. */
- (void)openWithCompletion:(Function)completion
{
    _original = nil;
    _etag = nil;

    var session = self;

    if (!([_key length] > 0))
    {
        _values = [CPMutableDictionary dictionaryWithDictionary:[_form instanceGiven:_given]];
        [self readThrough:YES completion:function()
        {
            [session openPart:0 completion:completion];
        }];
        return;
    }

    [_source readKey:_key form:_form completion:function(read, etag, error)
    {
        if (read == nil)
        {
            completion(error != nil ? error : ORMFormSessionError(@"The form's object could not be read."));
            return;
        }

        [session takeRead:read etag:etag];
        [session openPart:0 completion:completion];
    }];
}

- (void)takeRead:(CPDictionary)read etag:(CPString)etag
{
    _original = read;
    _etag = etag;
    _values = [CPMutableDictionary dictionaryWithDictionary:read];
}

#pragma mark Its other anchors

/* A form made or changed with others (docs/FORMS.md): each of its other
   anchors' forms, by name, opened with the same inputs, its values, the
   key of the object it edits (nil: a new one), and what the last save
   saved of it. A save writes them all as one; refused, none is, and what
   each other one is refused for is said under its name. */
- (void)setKey:(CPString)key ofForm:(CPString)name
{
    if (key != nil)
        [_partKeys setObject:key forKey:name];
    else
        [_partKeys removeObjectForKey:name];
}

- (CPDictionary)valuesOfForm:(CPString)name
{
    return [[_partValues objectForKey:name] copy];
}

- (void)setValue:(CPString)value forElement:(CPString)element ofForm:(CPString)name
{
    [[_partValues objectForKey:name] setObject:value != nil ? value : @"" forKey:element];
}

- (CPString)savedKeyOfForm:(CPString)name
{
    return [_partSavedKeys objectForKey:name];
}

/* Each other anchor's values read, from the one at the index on: its
   object's, or a new one's, the inputs in it. */
- (void)openPart:(int)index completion:(Function)completion
{
    var parts = [_form parts];

    if (index >= parts.length)
    {
        completion(nil);
        return;
    }

    var part = parts[index],
        name = [self nameOf:part],
        key = [_partKeys objectForKey:name],
        session = self;

    if (!([key length] > 0))
    {
        [_partValues setObject:[CPMutableDictionary dictionaryWithDictionary:[part instanceGiven:_given]] forKey:name];
        [self openPart:index + 1 completion:completion];
        return;
    }

    [_source readKey:key form:part completion:function(read, etag, error)
    {
        if (read == nil)
        {
            completion(error != nil ? error : ORMFormSessionError(@"The form's object could not be read."));
            return;
        }

        [session takeRead:read etag:etag ofPart:name];
        [session openPart:index + 1 completion:completion];
    }];
}

- (void)takeRead:(CPDictionary)read etag:(CPString)etag ofPart:(CPString)name
{
    [_partOriginals setObject:read forKey:name];

    if (etag != nil)
        [_partEtags setObject:etag forKey:name];

    [_partValues setObject:[CPMutableDictionary dictionaryWithDictionary:read] forKey:name];
}

#pragma mark Choices

/* A reference's choices for the values as they are (the vehicle's
   drivers): their keys, in order; an element's the model lists the values
   of (a fuel, a currency), the list. completion(choices, error): nil, and
   why, where they cannot be read. */
- (void)choicesNamed:(CPString)name completion:(Function)completion
{
    var items = [[_form elementNamed:name] items];

    if (items != nil)
    {
        completion(items, nil);
        return;
    }

    [_source choicesNamed:name form:_form values:[_values copy] completion:completion];
}

/* A repeat's rows (an order's lines), each its elements' text as the
   repeat's form has them; set all at once, as a view's table has them. */
- (CPArray)rowsOfRepeat:(CPString)name
{
    var rows = [_values objectForKey:name];

    return ORMPlanIsArray(rows) ? rows : [];
}

- (void)setRows:(CPArray)rows forRepeat:(CPString)name
{
    [_values setObject:rows != nil ? rows.slice() : [] forKey:name];
    /* What is worked out over them (a total of the lines), again. */
    _values = [CPMutableDictionary dictionaryWithDictionary:[_form instanceWithAggregates:_values]];
}

/* A reference's choices in a repeat's row, for its values as they are. */
- (void)choicesNamed:(CPString)name inRepeat:(CPString)repeat row:(int)row completion:(Function)completion
{
    var form = [_form repeatNamed:repeat],
        items = [[form elementNamed:name] items];

    if (items != nil)
    {
        completion(items, nil);
        return;
    }

    if (form == nil)
    {
        completion(nil, ORMFormSessionError(@"The form has no repeat " + repeat + @"."));
        return;
    }

    var rows = [self rowsOfRepeat:repeat],
        /* The row's values, over the form's: what its choices compare with
           may be the form's (a line's items, of the order's catalog). */
        values = [CPMutableDictionary dictionaryWithDictionary:_values];

    if (row >= 0 && row < rows.length)
        [values addEntriesFromDictionary:rows[row]];

    [_source choicesNamed:name form:form values:values completion:completion];
}

#pragma mark Saving

/* The values written into the object and saved: completion(YES, nil), its
   key the result. completion(NO, nil) where it is refused (errors),
   completion(NO, error) where it cannot be sent. */
- (void)saveWithCompletion:(Function)completion
{
    _errors = @{};
    _savedKey = nil;

    if (_submitting != nil)
    {
        var made = nil,
            refused = _submitting([_values copy], @ref(made));

        if ([refused count] > 0)
        {
            _errors = [refused copy];
            completion(NO, nil);
            return;
        }

        _savedKey = made != nil ? made : [_values objectForKey:[_form keyElement]];
        completion(YES, nil);
        return;
    }

    [ORMFormSession saveSessions:[self] completion:completion];
}

/* Every anchor of the session, the form's own first: its form, its values,
   as last read and their version, and what its refusals are said under. */
- (CPArray)addAnchorsTo:(CPArray)instances originals:(CPArray)originals etags:(CPArray)etags prefixes:(CPArray)prefixes
                  after:(CPString)prefix
{
    var forms = [_form].concat([_form parts]),
        parts = [_form parts];

    instances.push([_values copy]);
    originals.push(_original != nil ? _original : [CPNull null]);
    etags.push(_etag != nil ? _etag : [CPNull null]);

    for (var i = 0; i < parts.length; i++)
    {
        var name = [self nameOf:parts[i]],
            values = [_partValues objectForKey:name],
            original = [_partOriginals objectForKey:name],
            etag = [_partEtags objectForKey:name];

        instances.push(values != nil ? [values copy] : @{});
        originals.push(original != nil ? original : [CPNull null]);
        etags.push(etag != nil ? etag : [CPNull null]);
    }

    prefixes.push.apply(prefixes, [ORMForm errorPrefixesOf:forms after:prefix]);

    return forms;
}

/* What its sessions' save refused that is the session's, after its prefix:
   by its elements, as its own save says them. */
- (void)takeErrors:(CPDictionary)errors after:(CPString)prefix
{
    var own = @{},
        keys = [errors allKeys];

    for (var i = 0; i < keys.length; i++)
        if (keys[i].indexOf(prefix) === 0)
            [own setObject:[errors objectForKey:keys[i]] forKey:keys[i].substring(prefix.length)];

    _errors = own;
}

- (void)forgetSave
{
    _errors = @{};
    _savedKey = nil;
}

/* What the session's refusals are said under, of the sessions saved
   together: none for one alone, its place among several ("2/"). */
+ (CPString)errorPrefixOf:(int)index among:(int)count
{
    return count === 1 ? @"" : index + @"/";
}

/* Several sessions' values saved as one, through the source they share:
   the service sends one change set ($batch); refused, none is, and each
   session's errors say what it was refused for, as its own save would.
   completion(saved, error). A session that submits is saved on its own. */
+ (void)saveSessions:(CPArray)sessions completion:(Function)completion
{
    var source = sessions.length > 0 ? [sessions[0] source] : nil;

    for (var i = 0; i < sessions.length; i++)
        if (source == nil || [sessions[i] source] !== source || [sessions[i] submitting] != nil)
            return completion(NO, ORMFormSessionError(@"Sessions are saved together through one source, and none is submitted."));

    if (sessions.length === 0)
        return completion(YES, nil);

    var forms = [],
        instances = [],
        originals = [],
        etags = [],
        prefixes = [],
        anchors = [];

    for (var i = 0; i < sessions.length; i++)
    {
        [sessions[i] forgetSave];

        var own = [sessions[i] addAnchorsTo:instances originals:originals etags:etags prefixes:prefixes
                                      after:[self errorPrefixOf:i among:sessions.length]];

        anchors.push(own);
        forms = forms.concat(own);
    }

    [source saveForms:forms instances:instances originals:originals etags:etags prefixes:prefixes completion:function(keys, errors, error)
    {
        if ([errors count] > 0)
        {
            for (var i = 0; i < sessions.length; i++)
                [sessions[i] takeErrors:errors after:[self errorPrefixOf:i among:sessions.length]];

            return completion(NO, nil);
        }

        if (keys == nil)
            return completion(NO, error);

        [self readBack:sessions anchors:anchors keys:keys index:0 offset:0 completion:function()
        {
            completion(YES, nil);
        }];
    }];
}

/* Each session saved, from the one at the index on, read again: its
   anchors' keys from the offset in keys. */
+ (void)readBack:(CPArray)sessions anchors:(CPArray)anchors keys:(CPArray)keys index:(int)index offset:(int)offset
      completion:(Function)completion
{
    if (index >= sessions.length)
        return completion();

    var forms = anchors[index];

    [sessions[index] readBack:forms keys:keys.slice(offset, offset + forms.length) index:0 completion:function()
    {
        [self readBack:sessions anchors:anchors keys:keys index:index + 1 offset:offset + forms.length completion:completion];
    }];
}

/* Each anchor saved, from the one at the index on, read again as its source
   now has it: its key the result. */
- (void)readBack:(CPArray)forms keys:(CPArray)keys index:(int)index completion:(Function)completion
{
    if (index >= forms.length)
    {
        completion();
        return;
    }

    var form = forms[index],
        name = [self nameOf:form],
        key = index < [keys count] ? keys[index] : @"",
        session = self;

    if (index === 0)
    {
        _savedKey = key;
        _original = nil;
    }
    else
        [_partSavedKeys setObject:key forKey:name];

    if (!([key length] > 0))
    {
        [self readBack:forms keys:keys index:index + 1 completion:completion];
        return;
    }

    [_source readKey:key form:form completion:function(read, etag, error)
    {
        [session takeReadBack:read etag:etag index:index name:name];
        [session readBack:forms keys:keys index:index + 1 completion:completion];
    }];
}

- (void)takeReadBack:(CPDictionary)read etag:(CPString)etag index:(int)index name:(CPString)name
{
    if (index === 0)
    {
        _original = read;

        if (read != nil)
        {
            _etag = etag;
            _values = [CPMutableDictionary dictionaryWithDictionary:read];
        }
    }
    else if (read != nil)
        [self takeRead:read etag:etag ofPart:name];
}

@end
