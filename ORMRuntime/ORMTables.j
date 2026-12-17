/*
 * ORMTables.j
 * ORMKit for Cappuccino
 *
 * Translated from ORMKit's ORMRuntime/ORMTables.m.
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// What an app built from an ORM model runs, as data (docs/RUNTIME.md): the
// tables ORMKit's generator writes beside the code it generates, a property
// list in the app's resources (<Name>.ormplans), read by the driver.
//
//   {
//     format = 1;
//     model = Company;
//     queries = { Reporting = { entity = Employee; ... }; };
//     derivations = ( { text = "..."; root = Employee; plan = {...};
//                       target = worksIn; kind = value;
//                       backs = ( ( City, ( branches, employees ) ) ); } );
//     rules = { Person = ( { constraint = "..."; text = "..."; note = "...";
//                            keys = (...); deontic = NO; check = {...}; } ); };
//     ruleBacks = { Employee = ( ( City, ( branches, employees ) ) ); };
//     joined = { Customer = { hub = CRMCustomer; members = ( { entity = ...;
//                  via = ...; outer = YES; on = ( ( userId, userId ) );
//                  holds = ( balance ); } ); properties = { balance =
//                  ( balance, BillingAccount ); }; }; };
//   }
//
// What a later format names and this one does not read is left as it is.
//
// Not yet here: running a query (-runQuery:inContext:error:,
// -cursorForQuery:inContext:error:, -requestForQuery:model:error:), which
// come with the interpreter and ORMQueryOData.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import "ORMQueryPlan.j"

/* The format the tables are written in; a later one is refused. */
ORMTablesFormat = 1;

var ORMTablesError = function(text)
{
    return [CPError errorWithDomain:ORMQueryPlanErrorDomain code:4
                           userInfo:@{ CPLocalizedDescriptionKey: @"Not the model's tables: " + text }];
};

/* Text, not empty. */
var ORMIsText = function(value)
{
    return ORMPlanIsString(value) && value.length > 0;
};

/* [ entity, [ key, ... ] ], each a name. */
var ORMIsBack = function(back)
{
    if (!ORMPlanIsArray(back) || back.length !== 2 || !ORMIsText(back[0]) || !ORMPlanIsArray(back[1]))
        return NO;

    for (var i = 0; i < back[1].length; i++)
        if (!ORMIsText(back[1][i]))
            return NO;

    return YES;
};

/* A list of texts; of so many, where count is not 0. */
var ORMAreTexts = function(list, count)
{
    if (!ORMPlanIsArray(list) || (count > 0 && list.length !== count))
        return NO;

    for (var i = 0; i < list.length; i++)
        if (!ORMIsText(list[i]))
            return NO;

    return YES;
};

/* The keys of a property list's dictionary. */
var ORMTablesKeys = function(dictionary)
{
    return dictionary != nil ? [dictionary allKeys] : [];
};

/* A derived and stored fact type kept up to date at save
   (docs/DERIVATION.md): its plan reads the entity the property is of, its
   first column that object, its second what is derived for it. */
@implementation ORMStoredDerivation : CPObject
{
    /* The fact type's reading, to say which. */
    CPString     _text    @accessors(readonly, getter=text);
    /* The entity whose objects have the property. */
    CPString     _root    @accessors(readonly, getter=root);
    ORMQueryPlan _plan    @accessors(readonly, getter=plan);
    /* The property it is kept in, and what it holds: "value", "object"
       (one, or none where there are none or several), or "objects"; or
       "values", the properties a player of several identifying values is
       kept in (an absorbed Money's amount and currency), in targets, each
       set to its column after the first; or "flag", a unary's attribute,
       true for the objects the plan lists. */
    CPString     _target  @accessors(readonly, getter=target);
    CPString     _kind    @accessors(readonly, getter=kind);
    CPArray      _targets @accessors(readonly, getter=targets);
    /* Partly derived: what is derived is set where the rule derives
       something; elsewhere what was asserted stays. */
    BOOL         _partial @accessors(readonly, getter=partial);
    /* The ways back from a change to the objects it can affect: for each
       entity the plan reads through, the inverse keys from there to the
       root, [ entity, [ key, ... ] ]. */
    CPArray      _backs   @accessors(readonly, getter=backs);
}

+ (id)derivationWithText:(CPString)text root:(CPString)root plan:(ORMQueryPlan)plan targets:(CPArray)targets
                    kind:(CPString)kind partial:(BOOL)partial backs:(CPArray)backs
{
    var derivation = [self derivationWithText:text root:root plan:plan target:[targets firstObject] kind:kind backs:backs];
    derivation._targets = targets ? [targets copy] : nil;
    derivation._partial = !!partial;
    return derivation;
}

+ (id)derivationWithText:(CPString)text root:(CPString)root plan:(ORMQueryPlan)plan target:(CPString)target
                    kind:(CPString)kind backs:(CPArray)backs
{
    var derivation = [[self alloc] init];
    derivation._text = text;
    derivation._root = root;
    derivation._plan = plan;
    derivation._target = target;
    derivation._kind = kind;
    derivation._backs = backs ? [backs copy] : [];
    derivation._targets = target != nil ? [target] : [];
    derivation._partial = NO;
    return derivation;
}

- (id)propertyList
{
    var list = @{ @"text": _text || @"", @"root": _root, @"plan": [_plan propertyList], @"target": _target,
                  @"kind": _kind, @"backs": _backs };

    if ([_targets count] > 1)
        [list setObject:_targets forKey:@"targets"];

    if (_partial)
        [list setObject:YES forKey:@"partial"];

    return list;
}

+ (id)derivationWithPropertyList:(id)list failure:(Object)failure
{
    if (!ORMPlanIsDictionary(list))
    {
        failure.error = ORMTablesError(@"a derivation is a dictionary.");
        return nil;
    }

    var root = [list objectForKey:@"root"],
        target = [list objectForKey:@"target"],
        kind = [list objectForKey:@"kind"],
        backs = [list objectForKey:@"backs"],
        targets = [list objectForKey:@"targets"] || (target != nil ? [target] : []),
        texts = ORMPlanIsArray(targets) && targets.length > 0;

    for (var i = 0; texts && i < targets.length; i++)
        texts = ORMIsText(targets[i]);

    if (!ORMIsText(root) || !ORMIsText(target) || !ORMPlanIn([@"value", @"object", @"objects", @"values", @"flag"], kind)
        || !ORMPlanIsArray(backs) || !texts)
    {
        failure.error = ORMTablesError(@"a derivation has its root, target, kind (value, object, objects, values or flag) and backs.");
        return nil;
    }

    for (var i = 0; i < backs.length; i++)
    {
        if (!ORMIsBack(backs[i]))
        {
            failure.error = ORMTablesError(@"a derivation's way back is an entity and its keys.");
            return nil;
        }
    }

    var error = nil,
        plan = [ORMQueryPlan planWithPropertyList:[list objectForKey:@"plan"] error:@ref(error)];

    if (plan == nil)
    {
        failure.error = error;
        return nil;
    }

    /* A flag's lists its root alone: whether it is there. */
    var listed = kind === @"flag" ? 1 : 1 + targets.length;

    if ([plan entityName] !== root || [[plan columns] count] !== listed)
    {
        failure.error = ORMTablesError(@"a derivation's plan reads its root, and lists it and what it derives.");
        return nil;
    }

    return [self derivationWithText:[list objectForKey:@"text"] root:root plan:plan targets:targets kind:kind
                            partial:ORMPlanBool([list objectForKey:@"partial"]) backs:backs];
}

@end

#pragma mark Rules

var ORMRingProperties = [@"irreflexive", @"reflexive", @"purelyReflexive", @"symmetric", @"asymmetric", @"antisymmetric",
                         @"transitive", @"intransitive", @"stronglyIntransitive", @"acyclic"];

/* What a rule asks of an object (docs/RUNTIME.md), as a tree: a few kinds
   the driver knows, and plans for the rest.

     { present = key; }                 the property holds something: a
                                        to-many not empty, anything else set
     { true = key; }                    a unary's attribute is true
     { all = (...); } { any = (...); } { not = {...}; }
     { count = (...); atMost = 1; }     how many of the checks hold (or
                                        exactly = 1)
     { sets = (a, b); relation = disjoint; }   the related objects' sets
                                        (subset, equal)
     { ring = (acyclic, ...); key = k; }       each ring property of the
                                        relationship from the entity to
                                        itself
     { unique = (catalog, sku); }       no other object of the entity, saved
                                        or not, has the same values of the
                                        keys (when each is set)
     { compare = (a, b); comparison = ">="; }  when both are set
     { within = key; ranges = ( { min = 0; max = 17; } ); }   when set; a
                                        bound left out is none, minOpen and
                                        maxOpen YES where it is not reached
     { plan = {...}; }                  the plan reads the object: its
                                        condition holds of it */
@implementation ORMRuleCheck : CPObject
{
    /* "present", "true", "all", "any", "not", "count", "sets", "ring",
       "unique", "compare", "within", "plan". */
    CPString     _kind       @accessors(readonly, getter=kind);
    CPArray      _keys       @accessors(readonly, getter=keys);
    CPArray      _operands   @accessors(readonly, getter=operands);
    /* count's bound, and whether it is exact; sets' relation, ring's
       properties, compare's comparison. */
    unsigned     _number     @accessors(readonly, getter=number);
    BOOL         _exactly    @accessors(readonly, getter=exactly);
    CPString     _relation   @accessors(readonly, getter=relation);
    CPArray      _properties @accessors(readonly, getter=properties);
    CPString     _comparison @accessors(readonly, getter=comparison);
    /* within's: each { min, minOpen, max, maxOpen }, numbers. */
    CPArray      _ranges     @accessors(readonly, getter=ranges);
    ORMQueryPlan _plan       @accessors(readonly, getter=plan);
    /* As it was read. */
    CPDictionary _list;
}

- (id)init
{
    if (self = [super init])
    {
        _number = 0;
        _exactly = NO;
    }

    return self;
}

/* Whether it, or a check within it, is a plan's: asked by a plan checker
   (ORMValidator.j). */
- (BOOL)asksAPlan
{
    if (_plan != nil)
        return YES;

    for (var i = 0; i < [_operands count]; i++)
        if ([_operands[i] asksAPlan])
            return YES;

    return NO;
}

/* The operands of all, any, count, not: checks. */
+ (CPArray)operandsOf:(id)list failure:(Object)failure
{
    var items = ORMPlanIsArray(list) ? list : list != nil ? [list] : nil;

    if (items == nil)
    {
        failure.error = ORMTablesError(@"all, any, count and not are of checks.");
        return nil;
    }

    var operands = [];

    for (var i = 0; i < items.length; i++)
    {
        var operand = [self checkWithPropertyList:items[i] failure:failure];

        if (operand == nil)
            return nil;

        operands.push(operand);
    }

    return operands;
}

/* A check read from its property list; nil, and the error, where it is
   not one. */
+ (id)checkWithPropertyList:(id)list error:(/* @ref */ id)error
{
    var failure = { error: nil },
        check = [self checkWithPropertyList:list failure:failure];

    if (check == nil && error)
        @deref(error) = failure.error;

    return check;
}

+ (id)checkWithPropertyList:(id)list failure:(Object)failure
{
    if (!ORMPlanIsDictionary(list))
    {
        failure.error = ORMTablesError(@"a check is a dictionary.");
        return nil;
    }

    var check = [[self alloc] init],
        kinds = [@"present", @"true"];

    check._list = list;

    for (var i = 0; i < kinds.length; i++)
    {
        var kind = kinds[i];

        if ([list objectForKey:kind] != nil)
        {
            if (!ORMIsText([list objectForKey:kind]))
            {
                failure.error = ORMTablesError(kind + @" is of a key.");
                return nil;
            }

            check._kind = kind;
            check._keys = [[list objectForKey:kind]];
            return check;
        }
    }

    kinds = [@"all", @"any", @"not", @"count"];

    for (var i = 0; i < kinds.length; i++)
    {
        var kind = kinds[i];

        if ([list objectForKey:kind] == nil)
            continue;

        check._kind = kind;
        check._operands = [self operandsOf:[list objectForKey:kind] failure:failure];

        if (check._operands == nil)
            return nil;

        if (kind === @"not" && check._operands.length !== 1)
        {
            failure.error = ORMTablesError(@"not is of one check.");
            return nil;
        }

        if (kind === @"count")
        {
            var bound = [list objectForKey:@"atMost"];

            if (bound == nil)
                bound = [list objectForKey:@"exactly"];

            if (!ORMPlanIsNumber(bound))
            {
                failure.error = ORMTablesError(@"a count is at most, or exactly, a number.");
                return nil;
            }

            check._number = Math.max(0, Math.floor(Number(bound)));
            check._exactly = [list objectForKey:@"exactly"] != nil;
        }

        return check;
    }

    if ([list objectForKey:@"sets"] != nil)
    {
        check._kind = @"sets";
        check._keys = [list objectForKey:@"sets"];
        check._relation = [list objectForKey:@"relation"];

        if (!ORMAreTexts(check._keys, 2) || !ORMPlanIn([@"disjoint", @"subset", @"equal"], check._relation))
        {
            failure.error = ORMTablesError(@"sets are two keys, disjoint, a subset or equal.");
            return nil;
        }

        return check;
    }

    if ([list objectForKey:@"unique"] != nil)
    {
        check._kind = @"unique";
        check._keys = [list objectForKey:@"unique"];

        if (!ORMAreTexts(check._keys, 0) || check._keys.length === 0)
        {
            failure.error = ORMTablesError(@"a unique check is of keys.");
            return nil;
        }

        return check;
    }

    if ([list objectForKey:@"ring"] != nil)
    {
        check._kind = @"ring";
        check._properties = [list objectForKey:@"ring"];
        check._keys = ORMIsText([list objectForKey:@"key"]) ? [[list objectForKey:@"key"]] : nil;

        var known = ORMAreTexts(check._properties, 0) && check._properties.length > 0 && check._keys != nil;

        for (var i = 0; known && i < check._properties.length; i++)
            known = ORMPlanIn(ORMRingProperties, check._properties[i]);

        if (!known)
        {
            failure.error = ORMTablesError(@"a ring check is of ring properties, over a key.");
            return nil;
        }

        return check;
    }

    if ([list objectForKey:@"compare"] != nil)
    {
        check._kind = @"compare";
        check._keys = [list objectForKey:@"compare"];
        check._comparison = [list objectForKey:@"comparison"];

        if (!ORMAreTexts(check._keys, 2) || !ORMPlanIn([@"<", @"<=", @">", @">=", @"==", @"!="], check._comparison))
        {
            failure.error = ORMTablesError(@"a comparison is of two keys, by <, <=, >, >=, == or !=.");
            return nil;
        }

        return check;
    }

    if ([list objectForKey:@"within"] != nil)
    {
        check._kind = @"within";
        check._keys = ORMIsText([list objectForKey:@"within"]) ? [[list objectForKey:@"within"]] : nil;
        check._ranges = [list objectForKey:@"ranges"];

        var ranges = check._keys != nil && ORMPlanIsArray(check._ranges),
            bounds = [@"min", @"max", @"minOpen", @"maxOpen"];

        for (var i = 0; ranges && i < check._ranges.length; i++)
        {
            var range = check._ranges[i];

            ranges = ORMPlanIsDictionary(range);

            for (var b = 0; ranges && b < bounds.length; b++)
            {
                var value = [range objectForKey:bounds[b]];
                ranges = value == nil || ORMPlanIsNumber(value);
            }
        }

        if (!ranges)
        {
            failure.error = ORMTablesError(@"within is of a key, and ranges of numbers.");
            return nil;
        }

        return check;
    }

    if ([list objectForKey:@"plan"] != nil)
    {
        var error = nil;

        check._kind = @"plan";
        check._plan = [ORMQueryPlan planWithPropertyList:[list objectForKey:@"plan"] error:@ref(error)];

        if (check._plan == nil)
            failure.error = error;

        return check._plan != nil ? check : nil;
    }

    var first = [[list allKeys] firstObject];

    failure.error = ORMTablesError((first != nil ? ORMPlanSaid(first) : @"{}") + @" is no check.");
    return nil;
}

- (id)propertyList
{
    return _list;
}

@end

/* A rule an entity's objects are checked by: the constraint's name, what it
   says, the properties it is about (a rule query's: the object's own
   properties it reads, so a form can show it at their fields), whether it
   is an obligation to be told of (deontic) rather than enforced, and its
   check, which a valid object meets. */
@implementation ORMRule : CPObject
{
    CPString     _constraint @accessors(readonly, getter=constraint);
    CPString     _text       @accessors(readonly, getter=text);
    CPArray      _keys       @accessors(readonly, getter=keys);
    BOOL         _deontic    @accessors(readonly, getter=deontic);
    ORMRuleCheck _check      @accessors(readonly, getter=check);
    /* How far the check sees, to read. */
    CPString     _remark     @accessors(property=remark);
    /* The rule in the words of the domain: the model's note of it (its
       constraint's, rule query's or subtype fact's); for a rule the
       generator makes itself with no note in the model, a sentence in plain
       words; nil where it has none. */
    CPString     _note       @accessors(property=note);
}

+ (id)ruleNamed:(CPString)constraint text:(CPString)text keys:(CPArray)keys deontic:(BOOL)deontic check:(ORMRuleCheck)check
{
    var rule = [[self alloc] init];
    rule._constraint = constraint;
    rule._text = text;
    rule._keys = keys ? [keys copy] : [];
    rule._deontic = !!deontic;
    rule._check = check;
    return rule;
}

- (id)propertyList
{
    var list = @{ @"constraint": _constraint || @"", @"text": _text || @"", @"keys": _keys, @"deontic": _deontic };

    /* A check made, not read, has no list (Objective-C's literal would
       raise): the rule is written without it. */
    if ([_check propertyList] != nil)
        [list setObject:[_check propertyList] forKey:@"check"];

    if (_remark != nil)
        [list setObject:_remark forKey:@"remark"];

    if ([_note length] > 0)
        [list setObject:_note forKey:@"note"];

    return list;
}

+ (id)ruleWithPropertyList:(id)list failure:(Object)failure
{
    if (!ORMPlanIsDictionary(list) || !ORMAreTexts([list objectForKey:@"keys"] || [], 0))
    {
        failure.error = ORMTablesError(@"a rule is a dictionary, its keys names.");
        return nil;
    }

    var check = [ORMRuleCheck checkWithPropertyList:[list objectForKey:@"check"] failure:failure];

    if (check == nil)
        return nil;

    var rule = [self ruleNamed:[list objectForKey:@"constraint"] text:[list objectForKey:@"text"] keys:[list objectForKey:@"keys"]
                       deontic:ORMPlanBool([list objectForKey:@"deontic"]) check:check];

    [rule setRemark:[list objectForKey:@"remark"]];
    [rule setNote:ORMPlanIsString([list objectForKey:@"note"]) ? [list objectForKey:@"note"] : nil];

    return rule;
}

@end

#pragma mark Joined types

/* A member: its entity, the one it joins to, outer, the pairs it joins on,
   and what it holds, all names. */
var ORMIsMember = function(member)
{
    if (!ORMPlanIsDictionary(member) || !ORMIsText([member objectForKey:@"entity"]) || !ORMIsText([member objectForKey:@"via"])
        || !ORMPlanIsNumber([member objectForKey:@"outer"]) || !ORMAreTexts([member objectForKey:@"holds"], 0)
        || !ORMPlanIsArray([member objectForKey:@"on"]) || [member objectForKey:@"on"].length === 0)
        return NO;

    var on = [member objectForKey:@"on"];

    for (var i = 0; i < on.length; i++)
        if (!ORMAreTexts(on[i], 2))
            return NO;

    return YES;
};

/* An entity type kept in several entities (docs/JOINED-ENTITIES.md), as
   its façade class runs it: its hub, the entity every one has a row in;
   its members, each after the one it joins to:
   { entity, via, outer, on: [ [ via's key, its own ] ], holds: [ key ] };
   and the class's properties, by name: [ key, entity ]. */
@implementation ORMJoinedType : CPObject
{
    CPString     _hub        @accessors(readonly, getter=hub);
    CPArray      _members    @accessors(readonly, getter=members);
    CPDictionary _properties @accessors(readonly, getter=properties);
}

+ (id)typeWithHub:(CPString)hub members:(CPArray)members properties:(CPDictionary)properties
{
    var type = [[self alloc] init];
    type._hub = hub;
    type._members = members ? [members copy] : [];
    type._properties = properties ? [properties copy] : @{};
    return type;
}

/* The member that is the entity, or nil. */
- (CPDictionary)member:(CPString)entity
{
    for (var i = 0; i < [_members count]; i++)
        if (entity != nil && [_members[i] objectForKey:@"entity"] === entity)
            return _members[i];

    return nil;
}

- (id)propertyList
{
    return @{ @"hub": _hub, @"members": _members, @"properties": _properties };
}

+ (id)typeWithPropertyList:(id)list failure:(Object)failure
{
    var isDictionary = ORMPlanIsDictionary(list),
        members = isDictionary ? [list objectForKey:@"members"] : nil,
        properties = isDictionary ? [list objectForKey:@"properties"] : nil,
        valid = ORMIsText(isDictionary ? [list objectForKey:@"hub"] : nil) && ORMPlanIsArray(members) && ORMPlanIsDictionary(properties);

    for (var i = 0; valid && i < members.length; i++)
        valid = ORMIsMember(members[i]);

    var names = valid ? [properties allKeys] : [];

    for (var i = 0; valid && i < names.length; i++)
        valid = ORMIsText(names[i]) && ORMAreTexts([properties objectForKey:names[i]], 2);

    if (!valid)
    {
        failure.error = ORMTablesError(@"a joined type is its hub, its members and its properties.");
        return nil;
    }

    return [self typeWithHub:[list objectForKey:@"hub"] members:members properties:properties];
}

@end

#pragma mark The tables

var ORMRegisteredTables = @{};

@implementation ORMTables : CPObject
{
    CPString     _model       @accessors(readonly, getter=model);
    CPDictionary _queries     @accessors(readonly, getter=queries);
    /* In the order they run: each after those whose facts it reads. */
    CPArray      _derivations @accessors(readonly, getter=derivations);
    /* Each entity's rules, by its name; a subentity's objects meet its
       ancestors' too. */
    CPDictionary _rules       @accessors(readonly, getter=rules);
    /* The entities whose rules are checked again at save for each object a
       change reaches, and the ways back to them (as a derivation's). */
    CPDictionary _ruleBacks   @accessors(readonly, getter=ruleBacks);
    /* The joined entity types, by the name of their façade class. */
    CPDictionary _joined      @accessors(readonly, getter=joined);
    /* The model's reference data (docs/EXPRESSIONS.md), the objects every
       store starts with, in order: each { "entity": its entity's name,
       "key": the names of the attributes that find it, "values":
       { attribute: value }, "refs": { to-one relationship: index of the
       seed it reaches } }. A decimal's value is its text. Set once, as the
       tables are made. */
    CPArray      _seeds       @accessors(property=seeds);
    /* What a later format's tables say, kept as it is. */
    CPDictionary _others;
}

+ (id)tablesOfModel:(CPString)model queries:(CPDictionary)queries derivations:(CPArray)derivations
{
    var tables = [[self alloc] init];
    tables._model = model;
    tables._queries = queries || @{};
    tables._derivations = derivations || [];
    tables._rules = @{};
    tables._ruleBacks = @{};
    tables._joined = @{};
    tables._others = @{};
    return tables;
}

/* The same, with rules. */
+ (id)tablesOfModel:(CPString)model queries:(CPDictionary)queries derivations:(CPArray)derivations
              rules:(CPDictionary)rules ruleBacks:(CPDictionary)ruleBacks
{
    var tables = [self tablesOfModel:model queries:queries derivations:derivations];
    tables._rules = rules || @{};
    tables._ruleBacks = ruleBacks || @{};
    return tables;
}

/* The same tables, with these joined types. */
- (ORMTables)tablesWithJoined:(CPDictionary)joined
{
    var tables = [ORMTables tablesOfModel:_model queries:_queries derivations:_derivations rules:_rules ruleBacks:_ruleBacks];
    tables._joined = joined || @{};
    tables._seeds = _seeds;
    tables._others = _others;
    return tables;
}

/* As a property list, as ORMKit writes it. */
- (id)propertyList
{
    var list = [CPMutableDictionary dictionaryWithDictionary:_others];

    [list setObject:ORMTablesFormat forKey:@"format"];
    [list setObject:_model || @"" forKey:@"model"];

    var queries = @{},
        names = [_queries allKeys];

    for (var i = 0; i < names.length; i++)
        [queries setObject:[[_queries objectForKey:names[i]] propertyList] forKey:names[i]];

    [list setObject:queries forKey:@"queries"];

    var derivations = [];

    for (var i = 0; i < [_derivations count]; i++)
        derivations.push([_derivations[i] propertyList]);

    [list setObject:derivations forKey:@"derivations"];

    var rules = @{},
        entities = [_rules allKeys];

    for (var i = 0; i < entities.length; i++)
    {
        var items = [],
            each = [_rules objectForKey:entities[i]];

        for (var r = 0; r < [each count]; r++)
            items.push([each[r] propertyList]);

        [rules setObject:items forKey:entities[i]];
    }

    [list setObject:rules forKey:@"rules"];
    [list setObject:_ruleBacks forKey:@"ruleBacks"];

    var joined = @{},
        classes = [_joined allKeys];

    for (var i = 0; i < classes.length; i++)
        [joined setObject:[[_joined objectForKey:classes[i]] propertyList] forKey:classes[i]];

    [list setObject:joined forKey:@"joined"];

    if ([_seeds count] > 0)
        [list setObject:_seeds forKey:@"seeds"];

    return list;
}

/* The tables read back: nil, and why, for those of a later format, or
   with a part that is not what it says. */
+ (id)tablesWithPropertyList:(id)list error:(/* @ref */ id)error
{
    var failure = { error: nil },
        tables = [self tablesWithPropertyList:list failure:failure];

    if (tables == nil && error)
        @deref(error) = failure.error;

    return tables;
}

+ (id)tablesWithPropertyList:(id)list failure:(Object)failure
{
    if (!ORMPlanIsDictionary(list))
    {
        failure.error = ORMTablesError(@"they are a dictionary.");
        return nil;
    }

    var format = [list objectForKey:@"format"];

    if (typeof format !== "number" || Math.floor(format) <= 0 || Math.floor(format) > ORMTablesFormat)
    {
        failure.error = ORMTablesError(@"format " + ORMPlanSaid(format) + @" is not one this runtime reads (up to " + ORMTablesFormat + @").");
        return nil;
    }

    var queryLists = [list objectForKey:@"queries"] || @{},
        derivationLists = [list objectForKey:@"derivations"] || [];

    if (!ORMPlanIsDictionary(queryLists) || !ORMPlanIsArray(derivationLists))
    {
        failure.error = ORMTablesError(@"queries are a dictionary, derivations a list.");
        return nil;
    }

    var queries = @{},
        names = [queryLists allKeys];

    for (var i = 0; i < names.length; i++)
    {
        var error = nil,
            plan = [ORMQueryPlan planWithPropertyList:[queryLists objectForKey:names[i]] error:@ref(error)];

        if (plan == nil)
        {
            failure.error = error;
            return nil;
        }

        [queries setObject:plan forKey:names[i]];
    }

    var derivations = [];

    for (var i = 0; i < derivationLists.length; i++)
    {
        var derivation = [ORMStoredDerivation derivationWithPropertyList:derivationLists[i] failure:failure];

        if (derivation == nil)
            return nil;

        derivations.push(derivation);
    }

    var ruleLists = [list objectForKey:@"rules"] || @{},
        backLists = [list objectForKey:@"ruleBacks"] || @{};

    if (!ORMPlanIsDictionary(ruleLists) || !ORMPlanIsDictionary(backLists))
    {
        failure.error = ORMTablesError(@"rules and their ways back are by entity.");
        return nil;
    }

    var rules = @{},
        entities = [ruleLists allKeys];

    for (var i = 0; i < entities.length; i++)
    {
        var items = [],
            each = [ruleLists objectForKey:entities[i]],
            listed = ORMPlanIsArray(each) ? each : [0];

        for (var r = 0; r < listed.length; r++)
        {
            var rule = [ORMRule ruleWithPropertyList:listed[r] failure:failure];

            if (rule == nil)
                return nil;

            items.push(rule);
        }

        [rules setObject:items forKey:entities[i]];
    }

    entities = [backLists allKeys];

    for (var i = 0; i < entities.length; i++)
    {
        var backs = [backLists objectForKey:entities[i]],
            valid = ORMPlanIsArray(backs);

        for (var b = 0; valid && b < backs.length; b++)
            valid = ORMIsBack(backs[b]);

        if (!valid)
        {
            failure.error = ORMTablesError(@"a rule's way back is an entity and its keys.");
            return nil;
        }
    }

    var joinedLists = [list objectForKey:@"joined"] || @{};

    if (!ORMPlanIsDictionary(joinedLists))
    {
        failure.error = ORMTablesError(@"joined types are by their class's name.");
        return nil;
    }

    var joined = @{},
        classes = [joinedLists allKeys];

    for (var i = 0; i < classes.length; i++)
    {
        var type = [ORMJoinedType typeWithPropertyList:[joinedLists objectForKey:classes[i]] failure:failure];

        if (type == nil)
            return nil;

        [joined setObject:type forKey:classes[i]];
    }

    var tables = [self tablesOfModel:[list objectForKey:@"model"] queries:queries derivations:derivations rules:rules ruleBacks:backLists];

    tables._joined = joined;

    var seeds = [list objectForKey:@"seeds"] || [],
        valid = ORMPlanIsArray(seeds);

    for (var i = 0; valid && i < seeds.length; i++)
    {
        var seed = seeds[i];

        valid = ORMPlanIsDictionary(seed) && ORMPlanIsString([seed objectForKey:@"entity"]) && ORMPlanIsArray([seed objectForKey:@"key"])
            && ORMPlanIsDictionary([seed objectForKey:@"values"]) && ORMPlanIsDictionary([seed objectForKey:@"refs"] || @{});
    }

    if (!valid)
    {
        failure.error = ORMTablesError(@"a seed is an entity, its key, its values and its relationships.");
        return nil;
    }

    tables._seeds = seeds;

    var others = [CPMutableDictionary dictionaryWithDictionary:list];

    [others removeObjectsForKeys:[@"format", @"model", @"queries", @"derivations", @"rules", @"ruleBacks", @"joined", @"seeds"]];
    tables._others = others;

    return tables;
}

#pragma mark Reference data

/* The seeds in the context: each found by its key, or inserted, and given
   its values and relationships, so that what an app's reference data says
   is what the store has, the next time it is saved. NO, and why, where an
   entity or a property the seeds name is not the context's model's. */
- (BOOL)seedContext:(CPManagedObjectContext)context error:(/* @ref */ id)error
{
    var failure = { error: nil },
        seeded = [self seedContext:context failure:failure];

    if (!seeded && error)
        @deref(error) = failure.error;

    return seeded;
}

- (BOOL)seedContext:(CPManagedObjectContext)context failure:(Object)failure
{
    var entities = [[[context persistentStoreCoordinator] managedObjectModel] entitiesByName],
        objects = [];

    /* Each found or made, with its values; then what each reaches. */
    for (var i = 0; i < [_seeds count]; i++)
    {
        var seed = _seeds[i],
            entity = [entities objectForKey:[seed objectForKey:@"entity"]];

        if (entity == nil)
        {
            failure.error = ORMTablesError(@"the model has no entity " + ORMPlanSaid([seed objectForKey:@"entity"]) + @" to seed.");
            return NO;
        }

        var object = [entity seedObject:seed inContext:context failure:failure];

        if (object == nil)
            return NO;

        var values = [seed objectForKey:@"values"],
            names = [values allKeys];

        for (var n = 0; n < names.length; n++)
        {
            var attribute = [[entity attributesByName] objectForKey:names[n]];

            if (attribute == nil)
            {
                failure.error = ORMTablesError([entity name] + @" has no attribute " + names[n] + @" to seed.");
                return NO;
            }

            var value = [attribute seedValue:[values objectForKey:names[n]]],
                had = [object valueForKey:names[n]];

            if (!(had != nil && [had isEqual:value]))
                [object setValue:value forKey:names[n]];
        }

        objects.push(object);
    }

    for (var i = 0; i < [_seeds count]; i++)
    {
        var refs = [_seeds[i] objectForKey:@"refs"] || @{},
            object = objects[i],
            names = [refs allKeys];

        for (var n = 0; n < names.length; n++)
        {
            var index = [refs objectForKey:names[n]];

            if ([[[object entity] relationshipsByName] objectForKey:names[n]] == nil || typeof index !== "number" || index >= objects.length)
            {
                failure.error = ORMTablesError([[object entity] name] + @" has no relationship " + names[n] + @" to seed.");
                return NO;
            }

            if ([object valueForKey:names[n]] !== objects[index])
                [object setValue:objects[index] forKey:names[n]];
        }
    }

    return YES;
}

#pragma mark Found by name

/* Tables to be found by name, where they come from elsewhere than a
   bundle's resources: a test's, a download. nil unregisters. */
+ (void)registerTables:(ORMTables)tables named:(CPString)name
{
    if (tables != nil)
        [ORMRegisteredTables setObject:tables forKey:name];
    else
        [ORMRegisteredTables removeObjectForKey:name];
}

/* The tables of the model: those registered under its name, else
   <name>.ormplans in the main bundle's resources, read once (as a model's
   .momd is). nil, and why, where there are none or they cannot be read. */
+ (id)tablesNamed:(CPString)name error:(/* @ref */ id)error
{
    var tables = [ORMRegisteredTables objectForKey:name];

    if (tables != nil)
        return tables;

    var path = [[CPBundle mainBundle] pathForResource:name + @".ormplans"],
        data = path != nil ? [CPURLConnection sendSynchronousRequest:[CPURLRequest requestWithURL:[CPURL URLWithString:path]]
                                                   returningResponse:nil] : nil;

    if (data == nil || [data rawString] == nil || [data rawString].length === 0)
    {
        if (error)
            @deref(error) = ORMTablesError(@"no bundle has " + name + @".ormplans.");

        return nil;
    }

    var list = nil;

    try
    {
        list = [CPPropertyListSerialization propertyListFromData:data format:nil];
    }
    catch (exception)
    {
    }

    if (list == nil)
    {
        if (error)
            @deref(error) = ORMTablesError(path + @" cannot be read.");

        return nil;
    }

    tables = [self tablesWithPropertyList:list error:error];

    if (tables != nil)
        [ORMRegisteredTables setObject:tables forKey:name];

    return tables;
}

// LATER: running a query of the tables (-runQuery:…, -cursorForQuery:…,
// -requestForQuery:…), with ORMQueryInterpreter and ORMCursor.

@end

/* A seed's value as the attribute holds it: a decimal from its text. */
@implementation CPAttributeDescription (ORMTables)

- (id)seedValue:(id)value
{
    if ([self attributeType] === CPDecimalAttributeType && ORMPlanIsString(value))
        return [CPDecimalNumber decimalNumberWithString:value];

    return value;
}

@end

/* The seed's object in the context: the one its key finds, or a new one. */
@implementation CPEntityDescription (ORMTables)

- (CPManagedObject)seedObject:(CPDictionary)seed inContext:(CPManagedObjectContext)context failure:(Object)failure
{
    var values = [seed objectForKey:@"values"],
        keys = [seed objectForKey:@"key"],
        parts = [],
        arguments = [];

    for (var i = 0; i < keys.length; i++)
    {
        var attribute = [[self attributesByName] objectForKey:keys[i]],
            value = attribute != nil ? [attribute seedValue:[values objectForKey:keys[i]]] : nil;

        if (value == nil)
        {
            failure.error = ORMTablesError([self name] + @" has no key " + ORMPlanSaid(keys[i]) + @" to find a seed by.");
            return nil;
        }

        parts.push(keys[i] + @" == %@");
        arguments.push(value);
    }

    var found = [];

    if (parts.length > 0)
    {
        var fetch = [CPFetchRequest fetchRequestWithEntityName:[self name]],
            error = nil;

        [fetch setPredicate:[CPPredicate predicateWithFormat:parts.join(@" AND ") argumentArray:arguments]];
        [fetch setFetchLimit:1];
        found = [context executeFetchRequest:fetch error:@ref(error)];

        if (found == nil)
        {
            failure.error = error;
            return nil;
        }
    }

    return [found firstObject] || [CPEntityDescription insertNewObjectForEntityForName:[self name] inManagedObjectContext:context];
}

@end
