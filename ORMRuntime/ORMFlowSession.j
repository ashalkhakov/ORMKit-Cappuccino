/*
 * ORMFlowSession.j
 * ORMKit for Cappuccino
 *
 * Translated from ORMKit's ORMRuntime/ORMFlowSession.m.
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A flow being gone through (docs/FORMS.md, Flows), whatever shows its
// screens: an app's views of the forms (a window, a sheet over it, a list).
// Begun at an entry, it says the screen to show and what its form is given;
// each way taken (a row chosen, a control triggered, a form saved or
// refused or cancelled) says the next, its values worked out from the row,
// the result, or what a screen before had. It opens no view and saves
// nothing: those are the app's.
//
//   var flow = [ORMFlowSession flowNamed:@"Purchasing" error:@ref(error)],
//       step = [flow beginAt:@"Confirm" key:orderKey error:@ref(error)];
//   ... the app opens [step formName] on [step key], the user submits ...
//   var way = [flow wayOn:@"SubmitDone" control:nil];
//   step = way != nil ? [flow take:way row:nil result:savedKey values:[session values]] : nil;
//   if ([flow hasEnded]) ... the flow is done ...
//
// Read from what ormtool xforms --flow writes (<Flow>.ormflow), beside the
// forms' own.

@import <Foundation/Foundation.j>
@import "ORMFormValues.j"

var ORMFlowSessionError = function(text)
{
    return [CPError errorWithDomain:ORMFormErrorDomain code:2 userInfo:@{ CPLocalizedDescriptionKey: text }];
};

/* A value as text, as ORMKit says it (-description); nil for none. */
var ORMFlowText = function(value)
{
    if (value == nil || value === [CPNull null])
        return nil;

    return typeof value === "string" ? value : ORMPlanSaid(value);
};

/* A screen of a flow opened: the form it shows (or the list), what it was
   given, and the object it is on. */
@implementation ORMFlowStep : CPObject
{
    /* The screen's id in the flow, and its name. */
    CPString     _screen   @accessors(readonly, getter=screen);
    CPString     _name     @accessors(readonly, getter=name);
    /* Its form's name (an ORMForm's), or its list's (a query's); one of
       them. */
    CPString     _formName @accessors(readonly, getter=formName);
    CPString     _listName @accessors(readonly, getter=listName);
    /* What the way to it gave its form's inputs, by element. */
    CPDictionary _given    @accessors(readonly, getter=given);
    /* The object the form is on (its anchor given); nil for a new one. */
    CPString     _key      @accessors(readonly, getter=key);
    /* Opened over the screen before it (a modal form, returning what it
       made), not in its place. */
    BOOL         _overlay  @accessors(readonly, getter=isOverlay);
    /* An overlay's closed over it: what it gave back, by element of this
       screen's form. Empty otherwise. */
    CPDictionary _returned @accessors(readonly, getter=returned);
}

@end

/* A way on from a screen: on an action ("SubmitDone", "SubmitError",
   "Cancel", "RowChosen", "Trigger" a control), of a kind ("Navigate",
   "Overlay", "Back", "Close"), to a screen (nil for Back and Close). */
@implementation ORMFlowWay : CPObject
{
    CPString _from    @accessors(readonly, getter=from);
    CPString _on      @accessors(readonly, getter=on);
    CPString _control @accessors(readonly, getter=control);
    CPString _kind    @accessors(readonly, getter=kind);
    CPString _to      @accessors(readonly, getter=to);
    /* Each {element, from, anchor}. */
    CPArray  _gives   @accessors(readonly, getter=gives);
}

@end

@implementation ORMFlowSession : CPObject
{
    CPString     _name @accessors(readonly, getter=name);
    CPDictionary _screens;
    CPArray      _entries;
    CPArray      _ways;
    CPArray      _steps;
    /* What each screen had, by element, when it was left. */
    CPDictionary _known;
}

/* <name>.ormflow from the main bundle's resources, read synchronously (as
   a model's .momd is). */
+ (id)flowNamed:(CPString)name error:(/* @ref */ id)error
{
    var path = [[CPBundle mainBundle] pathForResource:name + @".ormflow"],
        data = path != nil ? [CPURLConnection sendSynchronousRequest:[CPURLRequest requestWithURL:[CPURL URLWithString:path]]
                                                   returningResponse:nil] : nil,
        list = nil;

    try
    {
        list = data != nil && [data rawString] ? [CPPropertyListSerialization propertyListFromData:data format:nil] : nil;
    }
    catch (exception)
    {
    }

    if (list == nil)
    {
        if (error)
            @deref(error) = ORMFlowSessionError(@"No bundle has " + name + @".ormflow.");

        return nil;
    }

    return [[self alloc] initWithPropertyList:list error:error];
}

- (id)initWithPropertyList:(id)list error:(/* @ref */ id)error
{
    self = [super init];

    if (self == nil)
        return nil;

    var isDictionary = ORMPlanIsDictionary(list),
        screens = isDictionary ? [list objectForKey:@"screens"] : nil,
        entries = isDictionary ? [list objectForKey:@"entries"] : nil,
        transitions = isDictionary ? [list objectForKey:@"transitions"] : nil;

    if (!isDictionary || [list objectForKey:@"format"] !== 1 || !ORMPlanIsDictionary(screens) || !ORMPlanIsArray(entries)
        || !ORMPlanIsArray(transitions))
    {
        if (error)
            @deref(error) = ORMFlowSessionError(@"Not a flow's contract (format 1: entries, screens, transitions), as ormtool xforms --flow writes it.");

        return nil;
    }

    _name = [list objectForKey:@"flow"];
    _screens = screens;
    _entries = entries;

    var ways = [];

    for (var i = 0; i < transitions.length; i++)
    {
        var each = transitions[i];

        if (!ORMPlanIsDictionary(each))
            continue;

        var way = [[ORMFlowWay alloc] init];

        way._from = [each objectForKey:@"from"];
        way._on = [each objectForKey:@"on"];
        way._control = [each objectForKey:@"control"];
        way._kind = [each objectForKey:@"kind"] != nil ? [each objectForKey:@"kind"] : @"Navigate";
        way._to = [each objectForKey:@"to"];
        way._gives = ORMPlanIsArray([each objectForKey:@"gives"]) ? [each objectForKey:@"gives"] : [];

        if (way._to != nil && [_screens objectForKey:way._to] == nil)
        {
            if (error)
                @deref(error) = ORMFlowSessionError(@"A way from " + ORMPlanSaid(way._from) + @" goes to " + way._to + @", no screen of the flow.");

            return nil;
        }

        ways.push(way);
    }

    _ways = ways;
    _steps = [];
    _known = @{};

    return self;
}

/* Its entries' names, in its order. */
- (CPArray)entryNames
{
    var names = [];

    for (var i = 0; i < _entries.length; i++)
        names.push([_entries[i] objectForKey:@"name"] || @"");

    return names;
}

- (ORMFlowStep)stepOfScreen:(CPString)screen given:(CPDictionary)given key:(CPString)key
{
    var said = [_screens objectForKey:screen],
        step = [[ORMFlowStep alloc] init];

    step._screen = screen;
    step._name = [said objectForKey:@"name"] != nil ? [said objectForKey:@"name"] : screen;
    step._formName = [said objectForKey:@"form"];
    step._listName = [said objectForKey:@"list"];
    step._given = given != nil ? given : @{};
    step._key = key;
    step._overlay = NO;
    step._returned = @{};

    return step;
}

- (ORMFlowStep)beginAt:(CPString)entryName key:(CPString)key error:(/* @ref */ id)error
{
    return [self beginAt:entryName key:key given:nil error:error];
}

/* Begun again at the entry of the name (nil: the first), its form on the
   object of the key (nil: a new one) and given these. nil, and why, where
   the flow has no such entry. */
- (ORMFlowStep)beginAt:(CPString)entryName key:(CPString)key given:(CPDictionary)given error:(/* @ref */ id)error
{
    var entry = nil;

    for (var i = 0; i < _entries.length; i++)
    {
        if (entryName == nil || [_entries[i] objectForKey:@"name"] === entryName)
        {
            entry = _entries[i];
            break;
        }
    }

    var screen = [entry objectForKey:@"screen"];

    if (screen == nil || [_screens objectForKey:screen] == nil)
    {
        if (error)
            @deref(error) = ORMFlowSessionError(entry == nil
                ? @"The flow " + (_name != nil ? _name : @"?") + @" has no entry " + (entryName != nil ? entryName : @"at all") + @"."
                : @"The entry " + ORMPlanSaid(entryName) + @" is to no screen of the flow.");

        return nil;
    }

    _steps = [];
    _known = @{};

    var step = [self stepOfScreen:screen given:given key:key];

    _steps.push(step);

    return step;
}

/* The screen it is at: the last opened; nil once it has gone back past the
   first, or closed it (ended). */
- (ORMFlowStep)step
{
    return [_steps lastObject];
}

/* Those open, the first first: each an overlay's under it. */
- (CPArray)steps
{
    return _steps.slice();
}

- (BOOL)hasEnded
{
    return _steps.length === 0;
}

/* The ways on from where it is, in the flow's order. */
- (CPArray)ways
{
    var screen = [[self step] screen],
        found = [];

    for (var i = 0; i < _ways.length; i++)
        if (screen != nil && [_ways[i] from] === screen)
            found.push(_ways[i]);

    return found;
}

/* The way on the action (a trigger's of the control); nil where the flow
   has none from here. */
- (ORMFlowWay)wayOn:(CPString)on control:(CPString)control
{
    var ways = [self ways];

    for (var i = 0; i < ways.length; i++)
        if (on != nil && [ways[i] on] === on && (control == nil || (control != nil && [ways[i] control] === control)))
            return ways[i];

    return nil;
}

/* The way taken from where it is: what it gives worked out from the row
   chosen's key (a list's), the key the screen saved (result) and the
   values it has (by element, kept for a screen after to give on); then the
   next screen opened on top of this one (Back comes back to it; an
   overlay's shown over it), this one left (Back), or the overlay closed
   and what it gives returned to the one under it (Close). The step it is
   at now; nil where it has ended. */
- (ORMFlowStep)take:(ORMFlowWay)way row:(CPString)rowKey result:(CPString)result values:(CPDictionary)values
{
    var from = [self step];

    if (from == nil || [way from] == nil || [way from] !== [from screen])
        return from;

    var had = @{},
        elements = [values allKeys] || [];

    for (var i = 0; i < elements.length; i++)
    {
        var text = ORMFlowText([values objectForKey:elements[i]]);

        if (text != nil)
            [had setObject:text forKey:elements[i]];
    }

    if (result != nil)
        [had setObject:result forKey:@""];

    [_known setObject:had forKey:[from screen]];

    /* What it gives: by element of the form it gives to, the anchor
       apart. */
    var given = @{},
        anchor = nil,
        gives = [way gives];

    for (var i = 0; i < gives.length; i++)
    {
        var give = gives[i],
            source = [give objectForKey:@"from"],
            value = nil;

        if (source === @"row")
            value = rowKey;
        else if (source === @"result")
            value = result;
        else if (typeof source === "string")
        {
            var dot = source.indexOf(@".");

            if (dot !== -1)
                value = [[_known objectForKey:source.substring(0, dot)] objectForKey:source.substring(dot + 1)];
        }

        if (value == nil)
            continue;

        if (ORMPlanBool([give objectForKey:@"anchor"]))
            anchor = value;
        else if ([give objectForKey:@"element"] != nil)
            [given setObject:value forKey:[give objectForKey:@"element"]];
    }

    if ([way kind] === @"Back" || [way kind] === @"Close")
    {
        _steps.pop();

        var under = [self step];

        if (under != nil)
        {
            /* Come back to: what a Close gives returned, nothing else. */
            var back = [self stepOfScreen:[under screen] given:[under given] key:[under key]];

            back._overlay = [under isOverlay];
            back._returned = [way kind] === @"Close" ? given : @{};
            _steps[_steps.length - 1] = back;
        }

        return [self step];
    }

    var next = [self stepOfScreen:[way to] given:given key:anchor];

    next._overlay = [way kind] === @"Overlay";
    _steps.push(next);

    return next;
}

@end
