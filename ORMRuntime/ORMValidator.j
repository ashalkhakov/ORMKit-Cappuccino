/*
 * ORMValidator.j
 * ORMKit for Cappuccino
 *
 * Translated from ORMKit's ORMRuntime/ORMValidator.m.
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// The model's rules Core Data cannot enforce, checked from the tables
// (docs/RUNTIME.md, docs/COREDATA-MAPPING.md): what the generated
// orm_validateConstraints: and orm_deonticViolations call.
//
// Each violation is a CPError like Core Data's own: CPCocoaErrorDomain,
// CPManagedObjectValidationError, the rule's note in the model as its
// description (its text where it has none), its text under
// "ORMVerbalization", the object and the first property under
// CPValidationObjectErrorKey and CPValidationKeyErrorKey, the constraint's
// name under "ORMConstraint" and the properties under "ORMKeys".
//
// What asks a rule's plan check of an object (ORMPlanChecking) answers
// -plan:holdsOf:, whether the plan's condition holds of it. ORMRuntime's is
// ORMQueryPlanChecker, by its interpreter; until it is here, a rule whose
// check asks a plan is left to whoever saves (the service).

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import "ORMTables.j"

/* Whether the value is an object deleted in its context, which counts for
   nothing: a to-many may hold it until the context's pending changes are
   processed (and after, where the rule is no action). */
var ORMIsDeleted = function(value)
{
    return value != nil && value.isa != nil && [value isKindOfClass:[CPManagedObject class]] && [value isDeleted];
};

/* What the property holds, as a set: nothing, one value, or a to-many's
   objects; none deleted. */
var ORMRelatedSet = function(object, key)
{
    var value = [object valueForKey:key];

    if (value == nil || ORMIsDeleted(value))
        return [CPSet set];

    var members = nil;

    if (value.isa != nil && [value isKindOfClass:[CPSet class]])
        members = value;
    else if (value.isa != nil && [value isKindOfClass:[CPOrderedSet class]])
        members = [value set];
    else if (ORMPlanIsArray(value))
        members = [CPSet setWithArray:value];
    else
        return [CPSet setWithObject:value];

    var all = [members allObjects];

    for (var i = 0; i < all.length; i++)
    {
        if (ORMIsDeleted(all[i]))
        {
            var live = [CPSet set];

            for (var j = 0; j < all.length; j++)
                if (!ORMIsDeleted(all[j]))
                    [live addObject:all[j]];

            return live;
        }
    }

    return members;
};

/* Everything reachable from the objects through the relationship, them
   included. */
var ORMReachable = function(from, key)
{
    var seen = [CPSet setWithSet:from],
        pending = [from allObjects].slice();

    while (pending.length > 0)
    {
        var next = [ORMRelatedSet(pending.pop(), key) allObjects];

        for (var i = 0; i < next.length; i++)
        {
            if (![seen containsObject:next[i]])
            {
                [seen addObject:next[i]];
                pending.push(next[i]);
            }
        }
    }

    return seen;
};

/* Whether the ring property holds of the object's relationship to objects
   of its own entity. */
var ORMRingHolds = function(property, object, key)
{
    var related = ORMRelatedSet(object, key);

    if (property === @"irreflexive")
        return ![related containsObject:object];

    /* Related to anything, related to itself. */
    if (property === @"reflexive")
        return [related count] === 0 || [related containsObject:object];

    if (property === @"purelyReflexive")
        return [related count] === 0 || [related isEqualToSet:[CPSet setWithObject:object]];

    if (property === @"acyclic")
        return ![ORMReachable(related, key) containsObject:object];

    var others = [related allObjects];

    if (property === @"stronglyIntransitive")
    {
        /* Nothing related directly is also reached the long way round. */
        var second = [CPSet set];

        for (var i = 0; i < others.length; i++)
            [second unionSet:ORMRelatedSet(others[i], key)];

        return ![ORMReachable(second, key) intersectsSet:related];
    }

    for (var i = 0; i < others.length; i++)
    {
        var other = others[i],
            back = ORMRelatedSet(other, key);

        if (property === @"symmetric" && ![back containsObject:object])
            return NO;

        if (property === @"asymmetric" && [back containsObject:object])
            return NO;

        if (property === @"antisymmetric" && other !== object && [back containsObject:object])
            return NO;

        if (property === @"transitive" && ![back isSubsetOfSet:related])
            return NO;

        if (property === @"intransitive" && [back intersectsSet:related])
            return NO;
    }

    return YES;
};

/* The two values compared by the comparison. */
var ORMCompares = function(a, b, comparison)
{
    var order = [a compare:b];

    if (comparison === @"<")
        return order === CPOrderedAscending;

    if (comparison === @"<=")
        return order !== CPOrderedDescending;

    if (comparison === @">")
        return order === CPOrderedDescending;

    if (comparison === @">=")
        return order !== CPOrderedAscending;

    if (comparison === @"==")
        return order === CPOrderedSame;

    return order !== CPOrderedSame;
};

/* Whether the number is within the range. */
var ORMWithin = function(value, range)
{
    var min = [range objectForKey:@"min"],
        max = [range objectForKey:@"max"];

    if (min != nil && (ORMPlanBool([range objectForKey:@"minOpen"]) ? value <= Number(min) : value < Number(min)))
        return NO;

    if (max != nil && (ORMPlanBool([range objectForKey:@"maxOpen"]) ? value >= Number(max) : value > Number(max)))
        return NO;

    return YES;
};

var ORMValidators = @{};

@implementation ORMValidator : CPObject
{
    ORMTables _tables      @accessors(readonly, getter=tables);
    /* What it asks a plan check of; ORMQueryPlanChecker where none is given
       (found by name: the validator does not import the interpreter). With
       none, a rule whose check asks a plan is not checked: it is left to
       whoever saves (the service). */
    id        _planChecker @accessors(property=planChecker);
}

- (id)initWithTables:(ORMTables)tables
{
    if (self = [super init])
    {
        _tables = tables;

        // LATER: ORMQueryPlanChecker, with the interpreter; until then a
        // plan rule is checked only by a checker given.
        var checker = CPClassFromString(@"ORMQueryPlanChecker");

        _planChecker = checker != nil ? [[checker alloc] init] : nil;
    }

    return self;
}

/* The validator of the tables of the name (+[ORMTables tablesNamed:]),
   made once; nil, and why, where there are none. */
+ (id)validatorNamed:(CPString)name error:(/* @ref */ id)error
{
    var tables = [ORMTables tablesNamed:name error:error];

    if (tables == nil)
        return nil;

    var validator = [ORMValidators objectForKey:name];

    if (validator == nil || [validator tables] !== tables)
    {
        validator = [[ORMValidator alloc] initWithTables:tables];
        [ORMValidators setObject:validator forKey:name];
    }

    return validator;
}

/* Whether the check holds of the object. */
- (BOOL)check:(ORMRuleCheck)check holdsOf:(CPManagedObject)object
{
    var kind = [check kind],
        key = [[check keys] firstObject];

    if (kind === @"present")
        return [ORMRelatedSet(object, key) count] > 0;

    /* A unary's attribute: absent is false. */
    if (kind === @"true")
        return ORMPlanBool([object valueForKey:key]);

    if (kind === @"all" || kind === @"any")
    {
        var all = kind === @"all",
            operands = [check operands];

        for (var i = 0; i < operands.length; i++)
            if ([self check:operands[i] holdsOf:object] !== all)
                return !all;

        return all;
    }

    if (kind === @"not")
        return ![self check:[[check operands] firstObject] holdsOf:object];

    if (kind === @"count")
    {
        var holding = 0,
            operands = [check operands];

        for (var i = 0; i < operands.length; i++)
            holding += [self check:operands[i] holdsOf:object] ? 1 : 0;

        return [check exactly] ? holding === [check number] : holding <= [check number];
    }

    if (kind === @"sets")
    {
        var a = ORMRelatedSet(object, key),
            b = ORMRelatedSet(object, [[check keys] lastObject]);

        if ([check relation] === @"disjoint")
            return ![a intersectsSet:b];

        return [check relation] === @"subset" ? [a isSubsetOfSet:b] : [a isEqualToSet:b];
    }

    if (kind === @"ring")
    {
        var properties = [check properties];

        for (var i = 0; i < properties.length; i++)
            if (!ORMRingHolds(properties[i], object, key))
                return NO;

        return YES;
    }

    if (kind === @"unique")
        return [object orm_isUniqueBy:[check keys]];

    if (kind === @"compare")
    {
        var a = [object valueForKey:key],
            b = [object valueForKey:[[check keys] lastObject]];

        /* When both are set. */
        return a == nil || b == nil || ORMCompares(a, b, [check comparison]);
    }

    if (kind === @"within")
    {
        var value = [object valueForKey:key];

        if (value == nil)
            return YES;

        var ranges = [check ranges];

        for (var i = 0; i < ranges.length; i++)
            if (ORMWithin([value doubleValue], ranges[i]))
                return YES;

        return NO;
    }

    if (kind === @"plan")
    {
        var model = [[object entity] managedObjectModel],
            entity = [[model entitiesByName] objectForKey:[[check plan] entityName]];

        if (entity == nil || ![[object entity] isKindOfEntity:entity])
            return NO;

        return _planChecker == nil || [_planChecker plan:[check plan] holdsOf:object];
    }

    return YES;
}

/* The rules of the object's entity, and its ancestors', it does not meet:
   the alethic ones, or the deontic. */
- (CPArray)violationsOf:(CPManagedObject)object deontic:(BOOL)deontic
{
    var violations = [],
        entities = [];

    /* The ancestors' rules first, as Core Data checks a superentity's. */
    for (var entity = [object entity]; entity != nil; entity = [entity superentity])
        entities.unshift(entity);

    for (var e = 0; e < entities.length; e++)
    {
        var rules = [[_tables rules] objectForKey:[entities[e] name]] || [];

        for (var i = 0; i < rules.length; i++)
        {
            var rule = rules[i];

            /* A plan's, with nothing to ask it of: not checked here. */
            if (_planChecker == nil && [[rule check] asksAPlan])
                continue;

            if ([rule deontic] === !!deontic && ![self check:[rule check] holdsOf:object])
                violations.push([object orm_violationOf:rule]);
        }
    }

    return violations;
}

/* NO, with the alethic violations in the error, where there are any. */
- (BOOL)validate:(CPManagedObject)object error:(/* @ref */ id)error
{
    return [ORMValidator report:[self violationsOf:object deontic:NO] error:error];
}

/* The violations as one error: the one, or a
   CPValidationMultipleErrorsError with them under CPDetailedErrorsKey. YES
   where there are none. */
+ (BOOL)report:(CPArray)violations error:(/* @ref */ id)error
{
    if ([violations count] === 0)
        return YES;

    if (error)
    {
        /* Under each name Apple's has filed them by: a reader looks under
           its own. */
        var info = @{ CPLocalizedDescriptionKey: @"Several constraints are violated." },
            keys = [CPDetailedErrorsKey, @"NSDetailedErrors", @"NSDetailedErrorsKey"];

        for (var i = 0; i < keys.length; i++)
            [info setObject:violations forKey:keys[i]];

        @deref(error) = [violations count] === 1
            ? violations[0]
            : [CPError errorWithDomain:CPCocoaErrorDomain code:CPValidationMultipleErrorsError userInfo:info];
    }

    return NO;
}

@end

@implementation CPManagedObject (ORMValidator)

- (CPError)orm_violationOf:(ORMRule)rule
{
    var info = @{},
        /* Objective-C's ?:, which keeps an empty text. */
        said = [rule text] != nil ? [rule text] : [rule constraint] != nil ? [rule constraint] : @"";

    [info setObject:[[rule note] length] > 0 ? [rule note] : said forKey:CPLocalizedDescriptionKey];
    [info setObject:said forKey:@"ORMVerbalization"];
    [info setObject:self forKey:CPValidationObjectErrorKey];

    if ([[rule keys] count] > 0)
        [info setObject:[[rule keys] firstObject] forKey:CPValidationKeyErrorKey];

    [info setObject:[rule constraint] != nil ? [rule constraint] : @"" forKey:@"ORMConstraint"];
    [info setObject:[rule keys] forKey:@"ORMKeys"];

    return [CPError errorWithDomain:CPCocoaErrorDomain code:CPManagedObjectValidationError userInfo:info];
}

/* No other object of the entity that has the keys (its own, or the topmost
   of its ancestors that has them all), saved or in the context, not
   deleted, has the object's values of them; one with a key not set holds.
   A store's own uniqueness constraint is not every store's (not
   FreeCoreData's), nor said in the model's words. */
- (BOOL)orm_isUniqueBy:(CPArray)keys
{
    var conditions = [],
        values = [];

    for (var i = 0; i < keys.length; i++)
    {
        var value = [self valueForKey:keys[i]];

        if (value == nil)
            return YES;

        conditions.push(@"%K == %@");
        values.push(keys[i]);
        values.push(value);
    }

    var entity = [self entity];

    while ([entity superentity] != nil)
    {
        var has = YES,
            properties = [[entity superentity] propertiesByName];

        for (var i = 0; i < keys.length; i++)
            has = has && [properties objectForKey:keys[i]] != nil;

        if (!has)
            break;

        entity = [entity superentity];
    }

    var fetch = [[CPFetchRequest alloc] init];

    [fetch setEntity:entity];
    [fetch setPredicate:[CPPredicate predicateWithFormat:conditions.join(@" AND ") argumentArray:values]];

    var alike = [[self managedObjectContext] executeFetchRequest:fetch error:nil] || [];

    for (var i = 0; i < alike.length; i++)
        if (alike[i] !== self && ![alike[i] isDeleted])
            return NO;

    return YES;
}

@end
