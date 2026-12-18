/*
 * ORMForm.j
 * ORMKit for Cappuccino
 *
 * Translated from ORMKit's ORMRuntime/ORMForm.m.
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A form as an app runs it (docs/FORMS.md, In and out): the table ormtool
// xforms writes beside the form's XForms document, <Form>.ormform, and what
// its abstract names stand for. It is the form's contract, whatever shows
// it: what it is given (its inputs), what is entered and shown, the choices
// it offers, and what a save writes, its result the object saved. A view
// of the app's own runs the same contract through ORMFormSession.
//
//   form:read              the object read, its row put into the instance
//   form:choices/<name>    a reference's choices: their keys
//   form:save              the instance written into the object
//
// The instance is a dictionary here, each element's text by its name, as
// XForms holds it. Each name is two ways: against the app's own store (Core
// Data, offline), or as requests to the model's OData service. Either way a
// refusal comes back as messages by element, to be shown at their
// controls.
//
//   {
//     format = 1;
//     form = RecordFillUp;
//     entity = FillUp;
//     key = id;                                 the anchor's key's element
//     elements = ( { name = mileageQuantity; kind = value;     value,
//                    type = "xsd:decimal";      reference or calculated
//                    column = 3; part = 0;      the read's column, a part
//                    written = YES; }, ... );   of a compound's list
//     read = { ... };                           its parameter the key's
//     choices = { driver = { all = {...};       with nothing to go by
//                            plan = {...};      by what it depends on,
//                            dependsOn = ( vehicle ); }; };   parameters
//     checkedWhereSubmitted = ( "..." );
//   }
//
// This file is the contract.
// LATER: the store's side and the service's, ORMForm+Store.j and
// ORMForm+Service.j.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import "ORMQueryPlan.j"
@import "ORMFormValues.j"

ORMFormFormat = 1;

/* An element of the instance: its name (the property's), what it holds,
   its XML Schema type, where the read has it, and whether a save writes
   it. A reference holds the key (the attribute keyName) of an object of
   entity. */
@implementation ORMFormElement : CPObject
{
    CPString     _name       @accessors(readonly, getter=name);
    /* "value", "reference", "calculated". */
    CPString     _kind       @accessors(readonly, getter=kind);
    CPString     _schemaType @accessors(readonly, getter=schemaType);
    /* CPNotFound where the read has none. */
    int          _column     @accessors(readonly, getter=column);
    /* Its place among a compound's parts, its column's list; CPNotFound for
       none. */
    int          _part       @accessors(readonly, getter=part);
    CPString     _entityName @accessors(readonly, getter=entityName);
    CPString     _keyName    @accessors(readonly, getter=keyName);
    BOOL         _written    @accessors(readonly, getter=written);
    /* A set of choices (FORMS.md, D17): the keys of the objects picked,
       space separated, in order, as an XForms select holds them; written as
       the whole of its to-many relationship. */
    BOOL         _many       @accessors(readonly, getter=many);
    /* What it is to whoever opens the form: "key" (the object's own),
       "given" (it comes in, and is not entered), "entered", "shown",
       "calculated", or "hidden" (read only to compute with). */
    CPString     _role       @accessors(readonly, getter=role);
    /* It comes in as the form opens (the vehicle it is for): one of the
       form's inputs, entered or not. */
    BOOL         _given      @accessors(readonly, getter=given);
    /* What the model calls it ("filled the tank", "driver"); its name in a
       table from before labels. */
    CPString     _label      @accessors(readonly, getter=label);
    /* What helps whoever enters it: its fact type's note in the model; nil
       where it has none or is only shown. */
    CPString     _hint       @accessors(readonly, getter=hint);
    /* It must be entered where it applies; NO where it may stay empty, or
       is needed only as other values are. */
    BOOL         _required   @accessors(readonly, getter=required);
    /* The values it may have, where the model lists them; nil for others. */
    CPArray      _items      @accessors(readonly, getter=items);
    /* Each item as a reader says it, where it is not the value itself; nil
       where they are. */
    CPArray      _itemLabels @accessors(readonly, getter=itemLabels);
    /* Beyond the anchor's own properties, the keys to it from the anchor;
       nil for its own. In an object the form owns, the group of it. */
    CPArray      _path       @accessors(readonly, getter=path);
    CPString     _group      @accessors(readonly, getter=group);
    /* In a subtype's part, its subentity: written, and relevant, where the
       object is one. */
    CPString     _subtype    @accessors(readonly, getter=subtype);
    /* Entered to find the object of a reference (docs/FORMS.md, D6): that
       reference's element; nil for others. */
    CPString     _identifies @accessors(readonly, getter=identifies);
    /* An aggregate over a repeat's rows (docs/FORMS.md, D14): its function
       ("count", "total", "avg", "max", "min") and the path to the values;
       nil for others. */
    CPDictionary _aggregate  @accessors(readonly, getter=aggregate);
    /* A value read on its own, by the anchor's key: the plan, and the
       column its value is in. */
    ORMQueryPlan _read       @accessors(readonly, getter=read);
    int          _readColumn @accessors(readonly, getter=readColumn);
}

/* The item's label: its itemLabels', else the item itself. */
- (CPString)labelOfItem:(CPString)item
{
    var index = item != nil && _items != nil ? [_items indexOfObject:item] : CPNotFound;

    return index !== CPNotFound && index < [_itemLabels count] ? _itemLabels[index] : item;
}

@end

/* Whether the value is text, as Objective-C's -isKindOfClass:[NSString
   class] asks. */
var ORMFormIsText = function(value)
{
    return typeof value === "string";
};

/* A property list's number as an NSUInteger. */
var ORMFormIndex = function(value)
{
    return typeof value === "number" ? Math.max(0, Math.floor(value)) : value === true ? 1 : 0;
};

var ORMRegisteredForms = @{};

@implementation ORMForm : CPObject
{
    CPString     _name                  @accessors(readonly, getter=name);
    CPString     _entityName            @accessors(readonly, getter=entityName);
    /* The element the anchor's key is in. */
    CPString     _keyElement            @accessors(readonly, getter=keyElement);
    CPArray      _elements              @accessors(readonly, getter=elements);
    /* The read: its parameter the key's element. */
    ORMQueryPlan _readPlan              @accessors(readonly, getter=readPlan);
    /* The forms it is made or changed with, one change set: a form each, in
       order; empty for one anchor. */
    CPArray      _parts                 @accessors(readonly, getter=parts);
    /* The service's action the form is submitted to; nil for a form that is
       saved. */
    CPString     _action                @accessors(readonly, getter=action);
    /* The app's words for the rules a save may be refused by, by name. */
    CPDictionary _messages              @accessors(readonly, getter=messages);
    /* The rules the form cannot check, said: the store or the service
       does. */
    CPArray      _checkedWhereSubmitted @accessors(readonly, getter=checkedWhereSubmitted);
    /* A repeat's element that holds the key of the object of the form it
       is in; nil for a form that is no repeat. */
    CPString     _linkElement           @accessors(readonly, getter=linkElement);
    /* A repeat that is a list (docs/FORMS.md, D9): its rows read, never
       written. */
    BOOL         _isList                @accessors(readonly, getter=isList);
    /* A repeat in a subtype's part: the subentity the object is to be for
       its rows; nil for one of every object. */
    CPString     _subtype               @accessors(readonly, getter=subtype);

    CPDictionary _list;
    CPDictionary _allChoices;
    CPDictionary _choicesBy;
    CPDictionary _dependsOn;
    CPDictionary _repeats;
    CPDictionary _identify;
    CPDictionary _identifiedBy;
    /* A repeat's: the element its rows' key is in, and the owned object's
       group they are written into; nil for the anchor's. */
    CPString     _from;
    CPString     _fromGroup;
}

/* The form of its table; nil, and why, where it is none. */
+ (id)formWithPropertyList:(id)list error:(/* @ref */ id)error
{
    var failure = { error: nil },
        form = [[self alloc] init];

    if (![form read:list failure:failure])
    {
        if (error)
            @deref(error) = failure.error;

        return nil;
    }

    return form;
}

/* The plan of a property list, or NO and its error in failure. */
- (ORMQueryPlan)plan:(id)list failure:(Object)failure
{
    var error = nil,
        plan = [ORMQueryPlan planWithPropertyList:list error:@ref(error)];

    if (plan == nil)
        failure.error = error;

    return plan;
}

- (BOOL)read:(id)list failure:(Object)failure
{
    if (!ORMPlanIsDictionary(list) || !ORMFormIsText([list objectForKey:@"entity"]) || !ORMPlanIsArray([list objectForKey:@"elements"]))
    {
        failure.error = ORMFormError(@"Not a form's table: it names its entity and its elements.");
        return NO;
    }

    if (ORMFormIndex([list objectForKey:@"format"]) > ORMFormFormat)
    {
        failure.error = ORMFormError(@"The form's table is of a later format.");
        return NO;
    }

    _list = list;
    _name = [list objectForKey:@"form"];
    _entityName = [list objectForKey:@"entity"];
    _keyElement = [list objectForKey:@"key"];

    var elements = [],
        items = [list objectForKey:@"elements"];

    for (var i = 0; i < items.length; i++)
    {
        var item = items[i];

        if (!ORMPlanIsDictionary(item) || !ORMFormIsText([item objectForKey:@"name"]))
        {
            failure.error = ORMFormError(@"An element has a name.");
            return NO;
        }

        var element = [[ORMFormElement alloc] init],
            labels = [item objectForKey:@"itemLabels"];

        element._name = [item objectForKey:@"name"];
        element._kind = [item objectForKey:@"kind"] != nil ? [item objectForKey:@"kind"] : @"value";
        element._schemaType = [item objectForKey:@"type"] != nil ? [item objectForKey:@"type"] : @"xsd:string";
        element._column = [item objectForKey:@"column"] != nil ? ORMFormIndex([item objectForKey:@"column"]) : CPNotFound;
        element._part = [item objectForKey:@"part"] != nil ? ORMFormIndex([item objectForKey:@"part"]) : CPNotFound;
        element._entityName = [item objectForKey:@"entity"];
        element._keyName = [item objectForKey:@"key"];
        element._written = ORMPlanBool([item objectForKey:@"written"]);
        element._many = ORMPlanBool([item objectForKey:@"many"]);
        element._given = ORMPlanBool([item objectForKey:@"given"]);
        element._label = [item objectForKey:@"label"] != nil ? [item objectForKey:@"label"] : element._name;
        element._hint = ORMFormIsText([item objectForKey:@"hint"]) ? [item objectForKey:@"hint"] : nil;
        element._required = ORMPlanBool([item objectForKey:@"required"]);
        element._items = ORMPlanIsArray([item objectForKey:@"items"]) ? [item objectForKey:@"items"] : nil;
        element._itemLabels = ORMPlanIsArray(labels) && labels.length === [element._items count] ? labels : nil;
        element._path = ORMPlanIsArray([item objectForKey:@"path"]) ? [item objectForKey:@"path"] : nil;
        element._group = ORMFormIsText([item objectForKey:@"group"]) ? [item objectForKey:@"group"] : nil;
        element._subtype = ORMFormIsText([item objectForKey:@"subtype"]) ? [item objectForKey:@"subtype"] : nil;
        element._identifies = ORMFormIsText([item objectForKey:@"identifies"]) ? [item objectForKey:@"identifies"] : nil;
        element._aggregate = ORMPlanIsDictionary([item objectForKey:@"aggregate"]) ? [item objectForKey:@"aggregate"] : nil;
        element._readColumn = 0;

        if (ORMPlanIsDictionary([item objectForKey:@"read"]))
        {
            element._read = [self plan:[item objectForKey:@"read"] failure:failure];

            if (element._read == nil)
                return NO;

            element._readColumn = ORMFormIndex([item objectForKey:@"readColumn"]);
        }

        /* A table from before roles: what it writes entered, the rest
           shown. */
        element._role = [item objectForKey:@"role"];

        if (element._role == nil)
            element._role = element._name === (_keyElement || @"") ? @"key"
                : element._kind === @"calculated" ? @"calculated"
                : element._written ? @"entered" : @"shown";

        elements.push(element);
    }

    _elements = elements;

    if ([list objectForKey:@"read"] != nil)
    {
        _readPlan = [self plan:[list objectForKey:@"read"] failure:failure];

        if (_readPlan == nil)
            return NO;
    }

    var all = @{},
        by = @{},
        dependsOn = @{},
        identify = @{},
        identifiedBy = @{},
        choices = [list objectForKey:@"choices"] || @{},
        names = [choices allKeys];

    for (var i = 0; i < names.length; i++)
    {
        var name = names[i],
            choice = [choices objectForKey:name];

        /* Found by values entered: no choices. */
        if ([choice objectForKey:@"identify"] != nil)
        {
            var plan = [self plan:[choice objectForKey:@"identify"] failure:failure];

            if (plan == nil)
                return NO;

            [identify setObject:plan forKey:name];
            [identifiedBy setObject:[choice objectForKey:@"identifiedBy"] || [] forKey:name];
            continue;
        }

        var plan = [self plan:[choice objectForKey:@"all"] failure:failure];

        if (plan == nil)
            return NO;

        [all setObject:plan forKey:name];

        if ([choice objectForKey:@"plan"] != nil)
        {
            plan = [self plan:[choice objectForKey:@"plan"] failure:failure];

            if (plan == nil)
                return NO;

            [by setObject:plan forKey:name];
            [dependsOn setObject:[choice objectForKey:@"dependsOn"] || [] forKey:name];
        }
    }

    _allChoices = all;
    _choicesBy = by;
    _identify = identify;
    _identifiedBy = identifiedBy;
    _dependsOn = dependsOn;
    _checkedWhereSubmitted = [list objectForKey:@"checkedWhereSubmitted"] || [];
    _action = ORMFormIsText([list objectForKey:@"action"]) ? [list objectForKey:@"action"] : nil;
    _messages = ORMPlanIsDictionary([list objectForKey:@"messages"]) ? [list objectForKey:@"messages"] : nil;

    var parts = [],
        tables = ORMPlanIsArray([list objectForKey:@"with"]) ? [list objectForKey:@"with"] : [];

    for (var i = 0; i < tables.length; i++)
    {
        var part = [[ORMForm alloc] init];

        if (![part read:tables[i] failure:failure])
            return NO;

        parts.push(part);
    }

    _parts = parts;
    _linkElement = [list objectForKey:@"link"];
    _isList = ORMPlanBool([list objectForKey:@"list"]);
    _from = ORMFormIsText([list objectForKey:@"from"]) ? [list objectForKey:@"from"] : nil;
    _fromGroup = ORMFormIsText([list objectForKey:@"fromGroup"]) ? [list objectForKey:@"fromGroup"] : nil;
    _subtype = ORMFormIsText([list objectForKey:@"subtype"]) ? [list objectForKey:@"subtype"] : nil;

    var repeats = @{},
        repeatTables = [list objectForKey:@"repeats"] || @{},
        repeatNames = [repeatTables allKeys];

    for (var i = 0; i < repeatNames.length; i++)
    {
        var repeat = [[ORMForm alloc] init];

        if (![repeat read:[repeatTables objectForKey:repeatNames[i]] failure:failure])
            return NO;

        if ([repeat linkElement] == nil)
        {
            failure.error = ORMFormError(@"The repeat " + repeatNames[i] + @" names no link to the form.");
            return NO;
        }

        [repeats setObject:repeat forKey:repeatNames[i]];
    }

    _repeats = repeats;
    return YES;
}

/* Its repeats (docs/FORMS.md: a step from the anchor to many, an order's
   lines), by the element each is: a form of its own each, over the objects
   linked to this one by its link element. In an instance a repeat's value
   is its rows: an array of instances, each as the repeat's form has
   them. */
- (CPArray)repeatNames
{
    return [[_repeats allKeys] sortedArrayUsingSelector:@selector(compare:)];
}

- (ORMForm)repeatNamed:(CPString)name
{
    return [_repeats objectForKey:name];
}

/* The element of the form whose value the repeat's rows are linked to;
   nil for the anchor's key. */
- (CPString)repeatFrom:(CPString)name
{
    return [[_repeats objectForKey:name] sourceElement];
}

/* A repeat's: the element of the form it is in that its rows are linked to
   (nil: the anchor's key), and the owned object's group they are written
   into (nil: the anchor). */
- (CPString)sourceElement
{
    return _from;
}

- (CPString)sourceGroup
{
    return _fromGroup;
}

- (id)propertyList
{
    return _list;
}

+ (void)registerForm:(ORMForm)form named:(CPString)name
{
    if (form != nil)
        [ORMRegisteredForms setObject:form forKey:name];
    else
        [ORMRegisteredForms removeObjectForKey:name];
}

/* <name>.ormform from the main bundle's resources, read once (as a model's
   .momd is), unless one was registered under the name. */
+ (id)formNamed:(CPString)name error:(/* @ref */ id)error
{
    var form = [ORMRegisteredForms objectForKey:name];

    if (form != nil)
        return form;

    var path = [[CPBundle mainBundle] pathForResource:name + @".ormform"],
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
            @deref(error) = ORMFormError(@"No bundle has " + name + @".ormform.");

        return nil;
    }

    form = [self formWithPropertyList:list error:error];

    if (form != nil)
        [ORMRegisteredForms setObject:form forKey:name];

    return form;
}

- (ORMFormElement)elementNamed:(CPString)name
{
    for (var i = 0; i < _elements.length; i++)
        if (name != nil && [_elements[i] name] === name)
            return _elements[i];

    return nil;
}

/* The form's inputs: the elements given as it opens, by name. */
- (CPArray)inputNames
{
    var names = [];

    for (var i = 0; i < _elements.length; i++)
        if ([_elements[i] given])
            names.push([_elements[i] name]);

    return names;
}

/* The references with choices, by element name. */
- (CPArray)choiceNames
{
    var names = [];

    for (var i = 0; i < _elements.length; i++)
        if ([_allChoices objectForKey:[_elements[i] name]] != nil)
            names.push([_elements[i] name]);

    return names;
}

/* The elements a reference's choices depend on. */
- (CPArray)elementsChoicesDependOn:(CPString)name
{
    return [_dependsOn objectForKey:name] || [];
}

/* Its choices' plan for the instance's values: by what it depends on where
   each has a value, else every one. nil, and why, for no reference. */
- (ORMQueryPlan)choicesPlanNamed:(CPString)name values:(CPDictionary)values error:(/* @ref */ id)error
{
    var all = [_allChoices objectForKey:name];

    if (all == nil)
    {
        if (error)
            @deref(error) = ORMFormError(name + @" has no choices.");

        return nil;
    }

    var by = [_choicesBy objectForKey:name],
        needed = [self elementsChoicesDependOn:name];

    for (var i = 0; i < needed.length; i++)
        by = [[values objectForKey:needed[i]] length] > 0 ? by : nil;

    return by != nil ? [by planBinding:values error:error] : all;
}

/* The references found by values entered, and the elements that find
   each. */
- (CPArray)identifiedNames
{
    var names = [];

    for (var i = 0; i < _elements.length; i++)
        if ([_identify objectForKey:[_elements[i] name]] != nil)
            names.push([_elements[i] name]);

    return names;
}

- (CPArray)elementsIdentifying:(CPString)name
{
    return [_identifiedBy objectForKey:name] || [];
}

/* What finds a reference's object for the instance's values: the objects
   of its type whose key they are. nil, and why, for none such. */
- (ORMQueryPlan)identifyPlanNamed:(CPString)name values:(CPDictionary)values error:(/* @ref */ id)error
{
    var plan = [_identify objectForKey:name];

    if (plan == nil)
    {
        if (error)
            @deref(error) = ORMFormError(name + @" is not found by values entered.");

        return nil;
    }

    return [plan planBinding:values error:error];
}

/* Whether nothing that finds the reference is entered. */
- (BOOL)noneIdentifying:(CPString)name in:(CPDictionary)values
{
    var each = [self elementsIdentifying:name];

    for (var i = 0; i < each.length; i++)
    {
        var value = [values objectForKey:each[i]];

        if (value != nil && ORMPlanSaid(value).length > 0)
            return NO;
    }

    return YES;
}

/* What a save is refused for where values entered find no object: "There
   is no Customer with that Email.", at the first element that finds it. */
- (CPString)unfoundMessageNamed:(CPString)name
{
    var reference = [self elementNamed:name],
        labels = [],
        each = [self elementsIdentifying:name];

    for (var i = 0; i < each.length; i++)
    {
        var label = [[self elementNamed:each[i]] label];
        labels.push(label != nil ? label : each[i]);
    }

    return @"There is no " + ([reference entityName] != nil ? [reference entityName] : name) + @" with that "
        + labels.join(@" and ") + @".";
}

#pragma mark The instance

/* An instance as the form opens on a new object: each element empty, but
   the values given (the vehicle it is for), a flag entered "false", and
   each repeat no rows. */
- (CPDictionary)instanceGiven:(CPDictionary)values
{
    var instance = @{};

    for (var i = 0; i < _elements.length; i++)
    {
        var element = _elements[i],
            /* A flag entered and not yet set is not so: "filled the tank"
               unticked is false, not missing. */
            none = [element role] === @"entered" && [[element schemaType] hasSuffix:@"boolean"] ? @"false" : @"",
            given = [values objectForKey:[element name]];

        [instance setObject:given != nil ? given : none forKey:[element name]];
    }

    var names = [_repeats allKeys];

    for (var i = 0; i < names.length; i++)
        [instance setObject:[] forKey:names[i]];

    return [self instanceWithAggregates:instance];
}

/* The instance with each element read on its own read so, from its rows
   (one row each, of the key). */
- (CPDictionary)instance:(CPDictionary)instance withOwnReads:(CPDictionary)rows
{
    var read = [CPMutableDictionary dictionaryWithDictionary:instance];

    for (var i = 0; i < _elements.length; i++)
    {
        var element = _elements[i],
            itsRows = [rows objectForKey:[element name]] || [],
            row = [itsRows firstObject];

        if ([element read] == nil)
            continue;

        var column = [element readColumn];

        if ([element many])
        {
            /* A set of choices: each row's object picked, by its key. */
            var keys = [];

            for (var r = 0; r < itsRows.length; r++)
            {
                var key = ORMFormText(column < [itsRows[r] count] ? itsRows[r][column] : nil, nil, [element keyName]);

                if (key.length > 0 && keys.indexOf(key) === -1)
                    keys.push(key);
            }

            [read setObject:ORMFormKeysText(keys) forKey:[element name]];
            continue;
        }

        var value = column < [row count] ? row[column] : nil;

        [read setObject:ORMFormText(value, [element schemaType], [element keyName]) forKey:[element name]];
    }

    return read;
}

/* The instance with each aggregate worked out over its rows as they are: a
   total and a count "0" over none, the others "". */
- (CPDictionary)instanceWithAggregates:(CPDictionary)instance
{
    var worked = [CPMutableDictionary dictionaryWithDictionary:instance];

    for (var i = 0; i < _elements.length; i++)
    {
        var element = _elements[i],
            path = [[element aggregate] objectForKey:@"path"],
            aggregateFunction = [[element aggregate] objectForKey:@"function"];

        if (!ORMPlanIsArray(path) || !ORMFormIsText(aggregateFunction))
            continue;

        var texts = [];

        ORMFormCollect(instance, path, texts);

        var sum = [CPDecimalNumber zero],
            most = nil,
            least = nil,
            count = 0;

        for (var t = 0; t < texts.length; t++)
        {
            var number = ORMFormDecimalOf(texts[t]);

            // CAPPUCCINO: not compared with +notANumber (ORMFormValues.j).
            if (number == nil || CPDecimalIsNotANumber([number decimalValue]))
                continue;

            count++;
            sum = [sum decimalNumberByAdding:number];
            most = most == nil || [number compare:most] === CPOrderedDescending ? number : most;
            least = least == nil || [number compare:least] === CPOrderedAscending ? number : least;
        }

        var value = @"";

        if (aggregateFunction === @"count")
            value = String(count);
        else if (aggregateFunction === @"total")
            value = [sum stringValue];
        else if (count > 0 && aggregateFunction === @"avg")
            value = [[sum decimalNumberByDividingBy:[CPDecimalNumber decimalNumberWithString:String(count)]] stringValue];
        else if (count > 0)
            value = [(aggregateFunction === @"max" ? most : least) stringValue] || @"";

        [worked setObject:value forKey:[element name]];
    }

    return worked;
}

/* A row of the read, from the store or the service, as the instance: each
   element's text from its column (a compound's from its part, a
   reference's key), xsd's lexical forms ("2026-11-10T08:30:00Z", "true",
   "40.5"). */
- (CPDictionary)instanceOfRow:(CPArray)row
{
    var instance = @{};

    for (var i = 0; i < _elements.length; i++)
    {
        var element = _elements[i],
            value = [element column] !== CPNotFound && [element column] < [row count] ? row[[element column]] : nil;

        if ([element part] !== CPNotFound && ORMPlanIsArray(value))
            value = [element part] < value.length ? value[[element part]] : nil;

        [instance setObject:ORMFormText(value, [element schemaType], [element keyName]) forKey:[element name]];
    }

    return instance;
}

/* The element that says which of its subtypes the object is; nil for a
   form with no subtype parts. */
- (ORMFormElement)subtypeElement
{
    for (var i = 0; i < _elements.length; i++)
        if ([_elements[i] kind] === @"subtype")
            return _elements[i];

    return nil;
}

/* The objects it owns (docs/FORMS.md), made and changed with the anchor,
   outer ones first: each {name, path, entity, label, needed}, its elements
   those of the group of its name. One not needed is made only where
   something of it is entered. */
- (CPArray)groups
{
    var groups = [_list objectForKey:@"groups"];

    return ORMPlanIsArray(groups) ? groups : [];
}

/* What a session's anchors' refusals are said under: the first form's by
   its elements, each other's by its name before them ("NewSupplier/");
   each after the prefix given ("2/" for the third of several sessions
   saved together). */
+ (CPArray)errorPrefixesOf:(CPArray)forms after:(CPString)prefix
{
    var prefixes = [];

    for (var i = 0; i < forms.length; i++)
        prefixes.push(i === 0 ? prefix : prefix + ([forms[i] name] || @"") + @"/");

    return prefixes;
}

/* What the error says, in the app's words where it is of a rule they say. */
- (CPString)messageOf:(CPError)error
{
    var rule = [[error userInfo] objectForKey:@"ORMConstraint"],
        said = ORMFormIsText(rule) ? [_messages objectForKey:rule] : nil;

    return said != nil ? said : ORMFormMessage(error);
}

/* Whether the entity, or one it is a kind of, is the form's anchor's. */
- (BOOL)isAnchor:(CPEntityDescription)entity
{
    for (var each = entity; each != nil; each = [each superentity])
        if ([each name] === _entityName)
            return YES;

    return entity == nil;
}

/* Where what an error says is said: of a rule over several of the anchor's
   properties (ORMKeys), at the first of them the form enters, not at what
   it is given, which the user cannot change; at its one property
   (CPValidationKeyErrorKey) where that is an element; else of the form,
   "". */
- (CPString)elementOfError:(CPError)error
{
    var info = [error userInfo],
        object = [info objectForKey:CPValidationObjectErrorKey];

    if (object != nil && [object respondsToSelector:@selector(entity)] && ![self isAnchor:[object entity]])
        return @"";

    var keys = [info objectForKey:@"ORMKeys"],
        listed = ORMPlanIsArray(keys) ? keys : [];

    for (var i = 0; i < listed.length; i++)
        if ([[self elementNamed:listed[i]] role] === @"entered")
            return listed[i];

    var key = [info objectForKey:CPValidationKeyErrorKey],
        element = key != nil ? [self elementNamed:key] : nil;

    return element != nil && [element role] !== @"given" && [element role] !== @"key" ? key : @"";
}

/* What a failed save's error says of each element, "" for the rest: a
   rule's said at the first of its properties (ORMKeys) the form enters, so
   that one the user cannot change (the vehicle given) is not where it is
   said; a rule of another object of the form's. */
- (CPDictionary)elementErrorsOf:(CPError)error
{
    var errors = @{},
        each = [[error userInfo] objectForKey:CPDetailedErrorsKey] || (error != nil ? [error] : []);

    for (var i = 0; i < each.length; i++)
        [self addErrorsOf:each[i] to:errors];

    return errors;
}

- (void)addErrorsOf:(CPError)one to:(CPMutableDictionary)errors
{
    var name = [self elementOfError:one],
        said = [errors objectForKey:name],
        message = [self messageOf:one];

    [errors setObject:said != nil ? said + @" " + message : message forKey:name];
}

@end

/* The texts at the path through rows: each row's, each of its rows' in
   turn. */
var ORMFormCollect = function(value, path, into)
{
    if (path.length === 0)
    {
        var text = value != nil ? ORMPlanSaid(value) : @"";

        if (text.length > 0)
            into.push(text);

        return;
    }

    if (ORMPlanIsArray(value))
    {
        for (var i = 0; i < value.length; i++)
            ORMFormCollect(value[i], path, into);

        return;
    }

    if (ORMPlanIsDictionary(value))
        ORMFormCollect([value objectForKey:path[0]], path.slice(1), into);
};

/* What the store says of a property, for the user. */
var ORMFormMessage = function(error)
{
    if ([error domain] === CPCocoaErrorDomain && [error code] === CPValidationMissingMandatoryPropertyError)
        return @"A value is required.";

    var description = [error localizedDescription];

    return description != nil ? description : @"";
};
