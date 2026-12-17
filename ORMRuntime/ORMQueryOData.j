/*
 * ORMQueryOData.j
 * ORMKit for Cappuccino
 *
 * Translated from ORMKit's ORMRuntime/ORMQueryOData.m.
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A query plan (ORMQueryPlan.j) as requests to the OData service ODataKit
// makes of the mapped model (ORMKit's docs/ODATA.md): what an application,
// a report or another service sends. Every name is ODataKit's (its
// property mapper's, of the model as Core Data describes it), the request
// is ODataKit's typed tree, and its URL is written by ODataKit's query
// builder.
//
//   the plan                              OData
//   read Employee                         Employees; a subentity's, cast:
//                                         Branches/Default.USbranch
//   compare, is set                       Rating gt 5, Branch ne null
//   some collection as x1 has ...         Awardeds/any(x1:...)
//   number of ... having ... > n          Cars/$count($filter=...) gt n, the
//                                         member $this (OData 4.01); any or
//                                         not any for some or none
//   sum of x.salary.usd over employees    Employees/aggregate(Salary/Usd with sum)
//   is a Professor                        isof(x1,Default.Professor)
//   is (the same object), is among        by key: x1/Id eq $it/Id; back
//                                         along the inverses to $it
//   ... match [read Branch ...]           a request made first (the service
//                                         has no $root), its rows put in the
//                                         filter by -filterJoining:error:
//   columns, order                        $select and $expand, $orderby
//   a union (variants)                    a request for each, their rows
//                                         together (ORMUnionReader)
//
// What OData cannot say (an aggregate of the members meeting conditions; a
// join whose objects depend on each object read) is noted. A name
// ODataKit's builders refuse (one that is no identifier, a model's
// OData.property, say) is an error: no request is made.
//
// The service's answers are JSON as ODataKit for Cappuccino gives it,
// plain JavaScript values: an object where ORMKit has a dictionary, null
// where it has NSNull. A member is read with ORMJSONOf, which answers nil
// for one missing and CPNull for null, as ORMKit's dictionaries do.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import <ODataKit/ODataApply.j>
@import <ODataKit/ODataExpression.j>
@import <ODataKit/ODataPropertyMapper.j>
@import <ODataKit/ODataQueryBuilder.j>
@import <ODataKit/ODataTransport.j>
@import "ORMQueryPlan.j"
@import "ORMTuple.j"
@import "ORMWindow.j"
@import "ORMCursor.j"
@import "ORMQueryInterpreter.j"

var ORMODataOperators = @{ @"=": @"eq", @"<>": @"ne", @"<": @"lt", @"<=": @"le", @">": @"gt", @">=": @"ge" };

/* Whether the text is a number, whole: NSScanner's -scanDouble: and
   -isAtEnd. */
var ORMIsNumber = function(text)
{
    return ORMPlanIsString(text) && /^\s*[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/.test(text);
};

var ORMODataError = function(text)
{
    return [CPError errorWithDomain:ORMQueryPlanErrorDomain code:2 userInfo:@{ CPLocalizedDescriptionKey: text }];
};

#pragma mark JSON

/* Whether a value is a JSON object: ORMKit's dictionary of an answer. */
var ORMJSONIsObject = function(value)
{
    return value != nil && typeof value === "object" && !Array.isArray(value) && value.isa == nil;
};

/* A member of a JSON object: nil where it has none, CPNull for null. */
var ORMJSONOf = function(json, name)
{
    if (!ORMJSONIsObject(json) || name == nil || !Object.prototype.hasOwnProperty.call(json, name))
        return nil;

    var value = json[name];

    return value === null ? [CPNull null] : value;
};

/* Whether two values are equal, as -isEqual: of JSON's values says. */
var ORMJSONEqual = function(left, right)
{
    return ORMTupleKeyOf(left) === ORMTupleKeyOf(right);
};

/* What -description says of a JSON value, which values of different kinds
   are compared by: a number's %0.16g, a truth 1 or 0. */
var ORMJSONDescription = function(value)
{
    if (typeof value === "number")
        return ORMPlanNumberText(value);

    if (typeof value === "boolean")
        return value ? @"1" : @"0";

    return ORMPlanIsString(value) ? value : ORMPlanSaid(value);
};

/* A JSON value's order against another: numbers (a decimal with either)
   by value, else by their descriptions. */
var ORMJSONValueOrder = function(left, right)
{
    if (ORMPlanIsNumeric(left) && ORMPlanIsNumeric(right))
        return ORMPlanOrder(left, right);

    return [ORMJSONDescription(left) compare:ORMJSONDescription(right)];
};

/* JSON values in order, as ORMJSONCompare compares them; nothing first. */
function ORMJSONOrder(/* id */ left, /* id */ right)
{
    var leftNull = left == nil || left === [CPNull null],
        rightNull = right == nil || right === [CPNull null];

    if (leftNull || rightNull)
        return leftNull === rightNull ? CPOrderedSame : leftNull ? CPOrderedAscending : CPOrderedDescending;

    return ORMJSONValueOrder(left, right);
}

function ORMJSONCompare(/* id */ left, /* CPString */ comparison, /* id */ right)
{
    /* As the interpreter's predicates have it: nothing equals nothing and
       no value; nothing is in no order. nil and CPNull alike. */
    var leftNull = left == nil || left === [CPNull null],
        rightNull = right == nil || right === [CPNull null];

    if (leftNull || rightNull)
    {
        if (comparison === @"=")
            return leftNull && rightNull;

        return comparison === @"<>" && !(leftNull && rightNull);
    }

    var order = ORMJSONValueOrder(left, right);

    if (comparison === @"=")
        return order === CPOrderedSame;

    if (comparison === @"<>")
        return order !== CPOrderedSame;

    if (comparison === @"<")
        return order === CPOrderedAscending;

    if (comparison === @"<=")
        return order !== CPOrderedDescending;

    if (comparison === @">")
        return order === CPOrderedDescending;

    return comparison === @">=" && order !== CPOrderedAscending;
}

/* The sum, average, greatest or least of values, as an array's
   @sum.self, @avg.self, @max.self and @min.self: a sum and an average a
   decimal, the greatest and least one of the values. */
var ORMJSONAggregate = function(values, aFunction)
{
    if (aFunction === @"max" || aFunction === @"min")
    {
        var best = nil;

        for (var i = 0; i < values.length; i++)
        {
            var order = best == nil ? nil : ORMJSONValueOrder(values[i], best);

            if (best == nil || (aFunction === @"max" ? order === CPOrderedDescending : order === CPOrderedAscending))
                best = values[i];
        }

        return best;
    }

    var sum = [CPDecimalNumber zero];

    for (var i = 0; i < values.length; i++)
        if (ORMPlanIsNumeric(values[i]))
            sum = [sum decimalNumberByAdding:ORMPlanDecimalOf(values[i])];

    if (aFunction === @"average")
        return values.length > 0 ? [sum decimalNumberByDividingBy:[CPDecimalNumber decimalNumberWithString:String(values.length)]] : nil;

    return sum;
};

/* A value as a key of a probe's index: a number, or text that is one, by
   its double, so that what compares equal meets (more may meet: the
   equality is still asked of what is found). */
var ORMJSONProbeKey = function(value)
{
    if (ORMPlanIsNumeric(value))
        return ORMTupleKeyOf(ORMPlanDoubleOf(value));

    if (ORMIsNumber(value))
        return ORMTupleKeyOf(Number(value));

    return ORMTupleKeyOf(value);
};

/* A computed value as an answer would have it: a moment as its text,
   yyyy-MM-dd'T'HH:mm:ss'Z' in UTC. */
var ORMJSONOfComputed = function(value)
{
    if (!(value instanceof Date))
        return value;

    var day = ORMPlanDayOf(value.getTime()),
        seconds = Math.floor(day[3] / 1000),
        pad = function(number, width) { var text = String(number); while (text.length < width) text = "0" + text; return text; };

    return pad(day[0], 4) + "-" + pad(day[1], 2) + "-" + pad(day[2], 2) + "T" + pad(Math.floor(seconds / 3600), 2) + ":"
        + pad(Math.floor(seconds / 60) % 60, 2) + ":" + pad(seconds % 60, 2) + "Z";
};

/* A value an answer gave, as a literal of the property at the wire path:
   a date or a GUID comes as text, and goes back typed, not as a string. */
var ORMLiteralAt = function(value, wire, entity, mapper)
{
    if (ORMPlanIsString(value) && entity != nil)
    {
        var at = entity,
            attribute = nil;

        for (var i = 0; i < wire.length; i++)
        {
            var property = [mapper propertyForWireName:wire[i] entity:at];

            if ([property isKindOfClass:[CPRelationshipDescription class]])
                at = [property destinationEntity];
            else
                attribute = [property isKindOfClass:[CPAttributeDescription class]] ? property : nil;
        }

        if (attribute != nil && ([attribute attributeType] === CPDateAttributeType || [attribute attributeType] === CPUUIDAttributeType))
        {
            var typed = [ODataExpression literalWithText:value];

            if (typed != nil)
                return typed;
        }
    }

    return [ODataExpression literalWithValue:value != nil ? value : [CPNull null]];
};

#pragma mark Joins, levels, grafts

@implementation ORMQueryODataJoin : CPObject
{
    /* Where its rows go in the request's filter, and the key
       -filterJoining: takes them by. */
    CPString          _name           @accessors(property=name);
    CPString          _entityName     @accessors(property=entityName);
    CPString          _collectionPath @accessors(property=collectionPath);
    ODataQueryOptions _options        @accessors(property=options);
    /* Each part: [its path on the request's side, its path on the joined
       rows], each a wire path ("CityStateCountry/Name"). */
    CPArray           _pairs          @accessors(property=pairs);
    /* Our side of each pair, as the filter says it (from a variable, where
       the join is inside a lambda). */
    CPArray           _ours           @accessors(property=ours);
    ODataPropertyMapper _mapper       @accessors(property=mapper);
    /* A page join's: the joined plan's filter, and our parts' key paths
       (the model's names), which the request selects. */
    ODataExpression   _joinedFilter   @accessors(property=joinedFilter);
    CPArray           _ourKeys        @accessors(property=ourKeys);
    /* What the joined objects must be of each object of the page that no
       equality says (o1, the object, bound): checked on the answers; with
       it, the joined objects are read whole enough for it (rowOptions), not
       grouped. */
    ORMPlanCondition  _check          @accessors(property=check);
    CPString          _outer          @accessors(property=outer);
    CPEntityDescription _entity       @accessors(property=entity);
    ODataQueryOptions _rowOptions     @accessors(property=rowOptions);
    /* The key paths of the object read the check looks at. */
    CPArray           _outerKeys      @accessors(property=outerKeys);
    /* A join read whole, narrowed to each page's values: for each value,
       [our path, the key of the entity it reaches or CPNull, their wire
       path]. nil where the page does not say them. */
    CPArray           _pageScope      @accessors(property=pageScope);
}

- (CPURL)URLWithServiceRoot:(CPURL)serviceRoot error:(@ref)error
{
    var builder = [[ODataQueryBuilder alloc] initWithMapper:_mapper serviceRoot:serviceRoot];

    return [builder URLForPath:_collectionPath options:_options error:error];
}

@end

/* A level of $select and $expand. */
@implementation ORMODataLevel : CPObject
{
    CPEntityDescription _entity       @accessors(property=entity);
    CPArray             _select       @accessors(property=select);
    CPArray             _expandNames  @accessors(property=expandNames);
    CPDictionary        _expand       @accessors(property=expand);
    /* An entity listed with no identifier: all of it. */
    BOOL                _all          @accessors(property=all);
    /* The relationship it is expanded by; nil at the top. */
    CPRelationshipDescription _relationship @accessors(property=relationship);
}

+ (ORMODataLevel)levelOf:(CPEntityDescription)entity
{
    var level = [[self alloc] init];

    level._entity = entity;
    level._select = [];
    level._expandNames = [];
    level._expand = @{};
    level._all = NO;

    return level;
}

- (ORMODataLevel)expanding:(CPString)name entity:(CPEntityDescription)entity relationship:(CPRelationshipDescription)relationship
{
    var level = [_expand objectForKey:name];

    if (level == nil)
    {
        level = [ORMODataLevel levelOf:entity];
        [level setRelationship:relationship];
        [_expand setObject:level forKey:name];
        _expandNames.push(name);
    }

    return level;
}

@end

/* A collection reached through a to-one, shared by the objects read that
   reach the same owner ("Vehicle/FillUps"): not expanded with each one,
   which is quadratic in what comes over the wire, but read once for each
   page's owners and put in their JSON (ORMQueryODataCursor -graft:). */
@implementation ORMODataGraft : CPObject
{
    /* From the object read to the owner, the owner's key, and the
       collection on it, by their wire names. */
    CPArray           _ownerWire      @accessors(property=ownerWire);
    CPString          _ownerKey       @accessors(property=ownerKey);
    CPString          _name           @accessors(property=name);
    /* The members: their collection, their way back to the owner, and what
       is read of them (the owner's key through that way too). */
    CPString          _collectionPath @accessors(property=collectionPath);
    CPString          _inverse        @accessors(property=inverse);
    CPEntityDescription _member       @accessors(property=member);
    ODataQueryOptions _options        @accessors(property=options);
}

@end

#pragma mark Rows from the service

/* An entity as the service answers it: its JSON, and what it is. */
@implementation ORMODataObject : CPObject
{
    Object              _json   @accessors(property=json);
    CPEntityDescription _entity @accessors(property=entity);
}

@end

var ORMODataObjectOf = function(json, entity)
{
    var object = [[ORMODataObject alloc] init];

    object._json = json;
    object._entity = entity;

    return object;
};

var ORMIsODataObject = function(value)
{
    return value != nil && value.isa != nil && [value isKindOfClass:[ORMODataObject class]];
};

/* The plan's rows of an object the service answers, as the interpreter's
   are a result set: a tuple for each way the object meets the conditions
   that bind (some, maybe, and the and and or around them), a value per
   column, evaluated on the JSON. What the plan asks besides, the request's
   filter has asked; inside a some, everything is asked here, of what the
   request expands for it (-neededPaths). */
@implementation ORMODataRows : CPObject
{
    ORMQueryPlan        _plan;
    CPEntityDescription _read;
    ODataPropertyMapper _mapper;
    /* The variables the columns list from: only what binds them makes rows
       differ. */
    Object              _listed;
    /* A bag's rows by group, where a group is a value (an identifier), by
       the rows answered. */
    Map                 _bagGroups;
    /* Each window value's windows, by partition, made once in the run; the
       partitions windowed of each bag; the bags another aggregate reads. */
    Map                 _windows;
    Object              _windowedGroups;
    Object              _plainBags;
    /* The equality on its member of each exists, count and aggregate with
       one (-[ORMPlanCondition memberProbe]); the members of each collection
       answered by their key, made once in the run, by the collection (a
       graft's, the same for each object of its owner). */
    Map                 _memberProbes;
    Map                 _memberIndexes;

    /* The answers of the batch evaluated (ORMCursor.j), by name: a bag's
       rows, a correlated join's objects (ORMODataObjects). */
    CPDictionary        _answers         @accessors(property=answers);
    /* The bags the service aggregates ($apply): their answers are
       [group, value] rows, a value for each group. */
    CPArray             _appliedBags     @accessors(property=appliedBags);
    /* The computed columns the service computes ($compute), by their
       index: the alias the answer has the value under. */
    CPDictionary        _computedAliases @accessors(property=computedAliases);
}

/* An answer by name. */
- (id)answerNamed:(CPString)name
{
    return name != nil ? [_answers objectForKey:name] : nil;
}

/* A join that binds: the joined objects read for the page with the pairs'
   values. */
- (CPArray)membersMatching:(ORMPlanCondition)condition object:(ORMODataObject)read bindings:(CPDictionary)bindings
{
    var joined = [self answerNamed:[[condition definition] name]],
        pairs = [condition pairs] || [],
        ours = [];

    for (var i = 0; i < pairs.length; i++)
    {
        var our = [[self valuesAt:pairs[i][0] object:read bindings:bindings] firstObject];

        if (our == nil || our === [CPNull null])
            return [];

        ours.push(our);
    }

    var found = [];

    for (var j = 0; j < [joined count]; j++)
        if ([self ours:ours equal:joined[j] pairs:pairs])
            found.push(joined[j]);

    return found;
}

/* Whether the joined object has our values at the pairs. */
- (BOOL)ours:(CPArray)ours equal:(ORMODataObject)theirs pairs:(CPArray)pairs
{
    for (var i = 0; i < pairs.length; i++)
    {
        var our = ours[i],
            their = [[self valuesAt:pairs[i][1] object:theirs bindings:@{}] firstObject],
            equal = ORMIsODataObject(our) ? [self object:our is:their] : ORMJSONCompare(our, @"=", their);

        if (!equal)
            return NO;
    }

    return YES;
}

/* Whether one of the join's objects has the pairs' values and meets its
   condition, the object read its plan's outer object. */
- (BOOL)matches:(ORMPlanCondition)condition object:(ORMODataObject)read bindings:(CPDictionary)bindings
{
    var joined = [self answerNamed:[[condition definition] name]];

    /* The filter's. */
    if (joined == nil)
        return YES;

    var pairs = [condition pairs] || [],
        ours = [];

    for (var i = 0; i < pairs.length; i++)
        ours.push([[self valuesAt:pairs[i][0] object:read bindings:bindings] firstObject]);

    var inner = [CPMutableDictionary dictionaryWithDictionary:bindings];

    if ([condition variable] != nil)
        [inner setObject:read forKey:[condition variable]];

    for (var j = 0; j < joined.length; j++)
        if ([self ours:ours equal:joined[j] pairs:pairs]
            && ([[condition plan] condition] == nil || [self holds:[[condition plan] condition] object:joined[j] bindings:inner]))
            return YES;

    return NO;
}

/* The aggregate's bag's rows of the group: those whose group column is
   the value, or the object (by its key). */
- (CPArray)rowsOf:(ORMPlanValue)value group:(id)group
{
    /* The bag's rows; or, where the service refused to aggregate it, those
       read in its aggregate's place. */
    var bagName = [[value bag] name],
        rows = [_answers objectForKey:bagName] || [_answers objectForKey:bagName + "." + [value function]],
        column = [[[[[value bag] plan] columns] valueForKey:@"nodeId"] indexOfObject:[value groupColumn] || @""];

    if (rows == nil || column === CPNotFound || group == nil || group === [CPNull null])
        return [];

    if (ORMIsODataObject(group))
    {
        var found = [];

        for (var i = 0; i < rows.length; i++)
        {
            var theirs = rows[i][column];

            if (ORMJSONIsObject(theirs) && [self object:ORMODataObjectOf(theirs, [group entity]) is:group])
                found.push(rows[i]);
        }

        return found;
    }

    if (_bagGroups == nil)
        _bagGroups = new Map();

    var groups = _bagGroups.get(rows);

    if (groups === undefined)
    {
        groups = {};

        for (var i = 0; i < rows.length; i++)
        {
            var theirs = rows[i][column];

            if (theirs == nil || theirs === [CPNull null])
                continue;

            var key = ORMTupleKeyOf(theirs);

            if (!groups.hasOwnProperty(key))
                groups[key] = [];

            groups[key].push(rows[i]);
        }

        _bagGroups.set(rows, groups);
    }

    var wanted = ORMTupleKeyOf(group);

    return groups.hasOwnProperty(wanted) ? groups[wanted] : [];
}

- (id)initWithPlan:(ORMQueryPlan)plan read:(CPEntityDescription)read mapper:(ODataPropertyMapper)mapper
{
    if (self = [super init])
    {
        _plan = plan;
        _read = read;
        _mapper = mapper;
        _listed = {};

        var columns = [plan columns] || [];

        for (var i = 0; i < columns.length; i++)
        {
            if ([[columns[i] path] variable] != nil)
                _listed[[[columns[i] path] variable]] = YES;

            /* A computed column's, what it is computed from. */
            var paths = [[columns[i] value] paths] || [];

            for (var p = 0; p < paths.length; p++)
                if ([paths[p] variable] != nil)
                    _listed[[paths[p] variable]] = YES;
        }

        _memberProbes = new Map();
        [self findProbes:[plan condition]];
        _answers = @{};
        _appliedBags = [];
        _computedAliases = @{};
    }

    return self;
}

- (void)findProbes:(ORMPlanCondition)condition
{
    if (condition == nil)
        return;

    var probe = [condition memberProbe];

    if (probe != nil)
        _memberProbes.set(condition, probe);

    var operands = [condition operands] || [];

    for (var i = 0; i < operands.length; i++)
        [self findProbes:operands[i]];

    [self findProbes:[condition operand]];
}

/* Whether a variable is one a column lists from. */
- (BOOL)isListed:(CPString)variable
{
    return variable != nil && _listed.hasOwnProperty(variable);
}

/* Whether the condition binds a variable a column lists from. */
- (BOOL)bindsListed:(ORMPlanCondition)condition
{
    if (condition == nil)
        return NO;

    var kind = [condition kind];

    if ((kind === ORMPlanExists || kind === ORMPlanMaybe) && [self isListed:[condition variable]])
        return YES;

    if (kind === ORMPlanMatches && [condition boundVariable] != nil
        && ([self isListed:[condition boundVariable]] || [self bindsListed:[condition operand]]))
        return YES;

    var operands = [condition operands] || [];

    for (var i = 0; i < operands.length; i++)
        if ([self bindsListed:operands[i]])
            return YES;

    return kind !== ORMPlanNot && [self bindsListed:[condition operand]];
}

- (CPString)wireOf:(CPPropertyDescription)property
{
    return [property isKindOfClass:[CPRelationshipDescription class]]
        ? [_mapper propertyForRelationship:property]
        : [_mapper propertyForAttribute:property];
}

#pragma mark What the rows read

/* A path's keys from the object read added to paths, where it has some. */
- (void)add:(ORMPlanPath)path bound:(CPDictionary)bound into:(CPArray)paths
{
    var keys = path != nil ? [path keysFromReadWith:bound] : nil;

    if (keys != nil)
        paths.push(keys);
}

/* The key paths the condition reads, from what bound says each variable
   is; at the top, only what binds a listed variable. */
- (void)collect:(ORMPlanCondition)condition bound:(CPDictionary)bound into:(CPArray)paths top:(BOOL)top
{
    if (condition == nil)
        return;

    var kind = [condition kind];

    if (top && (kind === ORMPlanAnd || kind === ORMPlanOr))
    {
        var operands = [condition operands] || [];

        for (var i = 0; i < operands.length; i++)
            [self collect:operands[i] bound:bound into:paths top:YES];

        return;
    }

    var binds = (kind === ORMPlanExists || kind === ORMPlanMaybe || (kind === ORMPlanMatches && [condition boundVariable] != nil))
        && [self bindsListed:condition];

    /* The filter's. */
    if (top && !binds)
        return;

    [self add:[condition path] bound:bound into:paths];
    [self add:[condition otherPath] bound:bound into:paths];

    var valuePaths = ([[condition left] paths] || []).concat([[condition right] paths] || []);

    for (var i = 0; i < valuePaths.length; i++)
        [self add:valuePaths[i] bound:bound into:paths];

    if (kind === ORMPlanMatches)
    {
        /* Our side of the pairs, and what the joined plan reads of the
           object read, its outer object. */
        var pairs = [condition pairs] || [];

        for (var i = 0; i < pairs.length; i++)
            [self add:pairs[i][0] bound:bound into:paths];

        if ([condition variable] != nil)
            [paths addObjectsFromArray:[self pathsOf:[[condition plan] condition] from:[condition variable]]];
    }

    if (kind === ORMPlanAmong)
    {
        var base = [condition otherPath] != nil ? [[condition otherPath] keysFromReadWith:bound] : [];

        if (base != nil)
            paths.push(base.concat([condition trail] || []));
    }

    var operands = [condition operands] || [];

    for (var i = 0; i < operands.length; i++)
        [self collect:operands[i] bound:bound into:paths top:NO];

    var inner = bound;

    if ([condition variable] != nil && kind !== ORMPlanMatches)
    {
        var collection = [[condition path] keysFromReadWith:bound];

        if (collection != nil)
        {
            inner = [CPMutableDictionary dictionaryWithDictionary:bound];
            [inner setObject:collection forKey:[condition variable]];
        }
    }

    [self add:[condition valuePath] bound:inner into:paths];

    /* A join's binding: what is asked of the object read in it. */
    if ((kind !== ORMPlanMatches || [condition boundVariable] != nil) && [condition operand] != nil)
        [self collect:[condition operand] bound:inner into:paths top:NO];
}

/* The key paths from the object read that the condition looks at, asked
   whole; those from the variable, when named, instead. */
- (CPArray)pathsOf:(ORMPlanCondition)condition from:(CPString)variable
{
    var paths = [];

    if (variable == nil)
    {
        [self collect:condition bound:@{} into:paths top:NO];

        return paths;
    }

    /* Each path from the variable, wherever it is. */
    var pending = condition != nil ? [condition] : [];

    while (pending.length > 0)
    {
        var at = pending.pop(),
            candidates = [[at path], [at otherPath], [at valuePath]].concat([[at left] paths] || [], [[at right] paths] || []);

        for (var i = 0; i < candidates.length; i++)
            if (candidates[i] != nil && [candidates[i] variable] === variable)
                paths.push([candidates[i] keys]);

        [pending addObjectsFromArray:[at operands] || []];

        if ([at operand] != nil)
            pending.push([at operand]);
    }

    return paths;
}

/* The key paths from the object read that the rows look at. */
- (CPArray)neededPaths
{
    var paths = [];

    [self collect:[_plan condition] bound:@{} into:paths top:YES];

    return paths;
}

#pragma mark Evaluating

/* The values at the path from an object the service answers: each member
   through a to-many; objects wrapped, values as the JSON has them; CPNull
   where it reaches nothing. */
- (CPArray)valuesAt:(ORMPlanPath)path object:(ORMODataObject)read bindings:(CPDictionary)bindings
{
    var base = [path variable] != nil ? [bindings objectForKey:[path variable]] : read;

    if (base == nil)
        return [[CPNull null]];

    var values = [base],
        steps = [path steps] || [];

    for (var s = 0; s < steps.length; s++)
    {
        var step = steps[s],
            next = [];

        for (var v = 0; v < values.length; v++)
        {
            var object = values[v];

            if (!ORMIsODataObject(object))
                continue;

            if ([step entityName] != nil)
            {
                var cast = [[[[object entity] managedObjectModel] entitiesByName] objectForKey:[step entityName]];

                next.push(ORMODataObjectOf([object json], cast || [object entity]));
                continue;
            }

            var property = [[[object entity] propertiesByName] objectForKey:[step key]];

            if (property == nil)
                continue;

            var json = ORMJSONOf([object json], [self wireOf:property]);

            if ([property isKindOfClass:[CPRelationshipDescription class]])
            {
                var destination = [property destinationEntity],
                    members = Array.isArray(json) ? json : (json != nil ? [json] : []);

                for (var m = 0; m < members.length; m++)
                    if (ORMJSONIsObject(members[m]))
                        next.push(ORMODataObjectOf(members[m], destination));
            }
            else
                next.push(json != nil ? json : [CPNull null]);
        }

        values = next;
    }

    return values.length > 0 ? values : [[CPNull null]];
}

/* The members a condition asks of: where it has an equality on its
   member, those with the value, by an index of the owner's members made
   once in the run; else every one. */
- (CPArray)membersOf:(ORMPlanCondition)condition object:(ORMODataObject)read bindings:(CPDictionary)bindings
{
    var probe = _memberProbes.get(condition),
        steps = [[condition path] steps] || [],
        key = steps.length > 0 ? [steps[steps.length - 1] key] : nil;

    if (probe === undefined || key == nil)
        return [self membersAt:[condition path] object:read bindings:bindings];

    var to = [ORMPlanPath pathFrom:[[condition path] variable] steps:steps.slice(0, steps.length - 1)],
        owners = [self valuesAt:to object:read bindings:bindings],
        owner = owners.length === 1 && ORMIsODataObject(owners[0]) ? owners[0] : nil,
        relationship = owner != nil ? [[[owner entity] propertiesByName] objectForKey:key] : nil,
        collection = [relationship isKindOfClass:[CPRelationshipDescription class]] ? ORMJSONOf([owner json], [self wireOf:relationship]) : nil,
        wanted = [self firstAt:probe[1] object:read bindings:bindings];

    if (!Array.isArray(collection) || wanted == nil || wanted === [CPNull null] || ORMIsODataObject(wanted))
        return [self membersAt:[condition path] object:read bindings:bindings];

    if (_memberIndexes == nil)
        _memberIndexes = new Map();

    var indexes = _memberIndexes.get(collection);

    if (indexes === undefined)
    {
        indexes = {};
        _memberIndexes.set(collection, indexes);
    }

    var subtype = probe[2] !== [CPNull null] ? probe[2] : nil,
        name = (subtype || @"") + "." + probe[0],
        index = indexes[name];

    if (index === undefined)
    {
        var destination = [relationship destinationEntity],
            keyed = subtype != nil ? [[[destination managedObjectModel] entitiesByName] objectForKey:subtype] : destination,
            keyPath = [ORMPlanPath pathFrom:nil keys:[probe[0]]];

        index = {};

        for (var i = 0; i < collection.length; i++)
        {
            var json = collection[i];

            if (!ORMJSONIsObject(json))
                continue;

            var member = ORMODataObjectOf(json, destination);

            if (keyed == nil || (subtype != nil && ![self object:member isOf:subtype]))
                continue;

            var value = [[self valuesAt:keyPath object:ORMODataObjectOf(json, keyed) bindings:@{}] firstObject];

            if (value == nil || value === [CPNull null] || ORMIsODataObject(value))
                continue;

            var probeKey = ORMJSONProbeKey(value);

            if (!index.hasOwnProperty(probeKey))
                index[probeKey] = [];

            index[probeKey].push(member);
        }

        indexes[name] = index;
    }

    var wantedKey = ORMJSONProbeKey(wanted);

    return index.hasOwnProperty(wantedKey) ? index[wantedKey] : [];
}

- (CPArray)membersAt:(ORMPlanPath)path object:(ORMODataObject)read bindings:(CPDictionary)bindings
{
    var values = [self valuesAt:path object:read bindings:bindings],
        members = [];

    for (var i = 0; i < values.length; i++)
        if (values[i] !== [CPNull null])
            members.push(values[i]);

    return members;
}

/* Whether a value is an object of the entity named, or of one under it.
   Its type: what @odata.type names, which a service writes only where it
   is not the one expected; else the one it was read as. */
- (BOOL)object:(id)value isOf:(CPString)entityName
{
    if (!ORMIsODataObject(value))
        return NO;

    var entity = [value entity],
        named = ORMJSONOf([value json], @"@odata.type");

    if (ORMPlanIsString(named))
    {
        var parts = named.split(".");

        entity = [[[[value entity] managedObjectModel] entitiesByName] objectForKey:parts[parts.length - 1]] || entity;
    }

    for (var at = entity; at != nil; at = [at superentity])
        if ([at name] === entityName)
            return YES;

    return NO;
}

/* Two objects one: their keys equal. */
- (BOOL)object:(id)left is:(id)right
{
    if (!ORMIsODataObject(left) || !ORMIsODataObject(right))
        return NO;

    var key = [_mapper keyAttributesForEntity:[left entity]];

    if (!([key count] > 0))
        return NO;

    for (var i = 0; i < key.length; i++)
    {
        var wire = [_mapper propertyForAttribute:key[i]],
            ours = ORMJSONOf([left json], wire),
            theirs = ORMJSONOf([right json], wire);

        if (ours == nil || !ORMJSONEqual(ours, theirs))
            return NO;
    }

    return YES;
}

/* The windows made, gone: a run starts without them. */
- (void)forgetWindows
{
    _windows = nil;
    _windowedGroups = nil;
    _plainBags = nil;
    _memberIndexes = nil;
}

/* Whether the bag's rows of the group are needed no more: only windows
   aggregate it, and the group's are made. */
- (BOOL)hasWindowsOfBag:(CPString)name group:(id)group
{
    return !(_plainBags != nil && _plainBags.hasOwnProperty(name)) && _windowedGroups != nil
        && _windowedGroups.hasOwnProperty(name) && _windowedGroups[name].hasOwnProperty(ORMTupleKeyOf(group));
}

/* A count or a sum of none is 0; the others none. */
var ORMODataOfNone = function(aFunction)
{
    return aFunction === @"count" || aFunction === @"sum" ? 0 : nil;
};

- (id)firstAt:(ORMPlanValue)value object:(ORMODataObject)read bindings:(CPDictionary)bindings
{
    var bag = [value bag],
        applied = bag != nil ? [bag name] + "." + [value function] : nil;

    if (applied != nil && [_appliedBags containsObject:applied])
    {
        /* Aggregated by the service: the group's value, as it is. */
        var group = [[self valuesAt:[value groupPath] object:read bindings:bindings] firstObject],
            rows = [_answers objectForKey:applied] || [];

        for (var i = 0; i < rows.length; i++)
            if (ORMJSONCompare(rows[i][0], @"=", group))
                return rows[i][rows[i].length - 1] !== [CPNull null] ? rows[i][rows[i].length - 1] : nil;

        /* A group with no tuples: a count or a total of none. */
        return ORMODataOfNone([value function]);
    }

    if (bag != nil)
        return [self aggregate:value object:read bindings:bindings];

    if ([value operands] != nil)
    {
        var operands = [value operands],
            values = [];

        for (var i = 0; i < operands.length; i++)
        {
            var each = [self firstAt:operands[i] object:read bindings:bindings];

            values.push(each != nil ? each : [CPNull null]);
        }

        return ORMJSONOfComputed(ORMPlanApply([value function], values));
    }

    return [value path] != nil ? [[self valuesAt:[value path] object:read bindings:bindings] firstObject] : [value JSONConstant];
}

/* An aggregate of the bag's rows of the group. */
- (id)aggregate:(ORMPlanValue)value object:(ORMODataObject)read bindings:(CPDictionary)bindings
{
    var bag = [value bag],
        group = [[self valuesAt:[value groupPath] object:read bindings:bindings] firstObject],
        nodeIds = [[[bag plan] columns] valueForKey:@"nodeId"],
        column = [nodeIds indexOfObject:[value column] || @""];

    /* Over a window: the group's rows sorted by its column once, the
       object's answered by its value. */
    if ([value windowColumn] != nil)
        return [self windowed:value group:group column:column object:read bindings:bindings];

    if (_plainBags == nil)
        _plainBags = {};

    _plainBags[[bag name]] = YES;

    /* For several nodes: the rows whose other group columns are theirs. */
    var also = [],
        alsoColumns = [value alsoColumns] || [];

    for (var i = 0; i < alsoColumns.length; i++)
    {
        var alsoValue = [self firstAt:[value alsoValues][i] object:read bindings:bindings];

        also.push([[nodeIds indexOfObject:alsoColumns[i]], alsoValue != nil ? alsoValue : [CPNull null]]);
    }

    var values = [],
        distinct = {},
        distinctCount = 0,
        distinctValue = nil,
        set = 0,
        rows = [self rowsOf:value group:group],
        aFunction = [value function];

    for (var r = 0; r < rows.length; r++)
    {
        var row = rows[r],
            theirs = YES;

        for (var a = 0; a < also.length; a++)
            theirs = theirs && also[a][0] !== CPNotFound && also[a][0] < row.length && also[a][1] !== [CPNull null]
                && ORMJSONCompare(row[also[a][0]], @"=", also[a][1]);

        if (!theirs)
            continue;

        var each = column !== CPNotFound ? row[column] : [CPNull null];

        if (each == nil)
            each = [CPNull null];

        if (each !== [CPNull null])
        {
            set++;

            var key = ORMTupleKeyOf(each);

            if (!distinct.hasOwnProperty(key))
            {
                distinct[key] = YES;
                distinctCount++;
                distinctValue = each;
            }
        }

        /* Numbers; the greatest or least of anything else compared too. */
        if (ORMPlanIsNumeric(each) || (each !== [CPNull null] && (aFunction === @"max" || aFunction === @"min")))
            values.push(each);
    }

    if (aFunction === @"count")
        return set;

    /* The one value; none where there is none, or more than one. */
    if (aFunction === @"value")
        return distinctCount === 1 ? distinctValue : nil;

    if (aFunction === @"distinct")
        return distinctCount;

    if (values.length === 0)
        return aFunction === @"sum" ? 0 : nil;

    return ORMJSONAggregate(values, aFunction);
}

/* An aggregate over a window: the group's windows made once, the
   object's answered by its value. */
- (id)windowed:(ORMPlanValue)value group:(id)group column:(int)column object:(ORMODataObject)read bindings:(CPDictionary)bindings
{
    var bag = [value bag],
        nodeIds = [[[bag plan] columns] valueForKey:@"nodeId"],
        groupKey = ORMTupleKeyOf(group);

    if (_windows == nil)
    {
        _windows = new Map();
        _windowedGroups = {};
    }

    var made = _windows.get(value);

    if (made === undefined)
    {
        made = {};
        _windows.set(value, made);
    }

    var windows = group != nil && made.hasOwnProperty(groupKey) ? made[groupKey] : nil;

    if (windows == nil && group != nil)
    {
        var key = [nodeIds indexOfObject:[value windowColumn]],
            alsoIndexes = [],
            alsoColumns = [value alsoColumns] || [];

        for (var i = 0; i < alsoColumns.length; i++)
            alsoIndexes.push([nodeIds indexOfObject:alsoColumns[i]]);

        windows = ORMWindowsOf([self rowsOf:value group:group], key, column !== CPNotFound ? column : key, alsoIndexes,
                               [value function], ORMJSONOrder);
        made[groupKey] = windows;

        if (!_windowedGroups.hasOwnProperty([bag name]))
            _windowedGroups[[bag name]] = {};

        _windowedGroups[[bag name]][groupKey] = YES;
    }

    /* Within the partition, of the rows whose other columns are the
       object's values. */
    if ([[value alsoColumns] count] > 0)
    {
        var values = [],
            alsoValues = [value alsoValues];

        for (var i = 0; i < alsoValues.length; i++)
        {
            var each = [self firstAt:alsoValues[i] object:read bindings:bindings];

            values.push(each != nil ? each : [CPNull null]);
        }

        windows = windows != nil ? [windows objectForKey:[[ORMTuple tupleWithValues:values] key]] : nil;
    }

    if (windows == nil)
        return ORMODataOfNone([value function]);

    return [windows aggregateWhereKey:[value windowComparison]
                                 than:[self firstAt:[value windowValue] object:read bindings:bindings]
                                  and:[value windowOtherComparison]
                                 than:[value windowOtherValue] != nil ? [self firstAt:[value windowOtherValue] object:read bindings:bindings] : nil];
}

/* Whether the condition holds of the object, the variables bound. */
- (BOOL)holds:(ORMPlanCondition)condition object:(ORMODataObject)read bindings:(CPDictionary)bindings
{
    var kind = [condition kind],
        operands = [condition operands] || [];

    switch (kind)
    {
        case ORMPlanAnd:
            for (var i = 0; i < operands.length; i++)
                if (![self holds:operands[i] object:read bindings:bindings])
                    return NO;

            return YES;

        case ORMPlanOr:
            for (var i = 0; i < operands.length; i++)
                if ([self holds:operands[i] object:read bindings:bindings])
                    return YES;

            return NO;

        case ORMPlanNot:
            return ![self holds:[condition operand] object:read bindings:bindings];

        case ORMPlanCompare:
            return ORMJSONCompare([self firstAt:[condition left] object:read bindings:bindings], [condition comparison],
                                  [self firstAt:[condition right] object:read bindings:bindings]);

        case ORMPlanNotNull:
            return [self membersAt:[condition path] object:read bindings:bindings].length > 0;

        case ORMPlanExists:
        case ORMPlanCount:
        case ORMPlanAggregate:
            return [self holdsOfMembers:condition object:read bindings:bindings];

        case ORMPlanSame:
            return [self object:[[self valuesAt:[condition path] object:read bindings:bindings] firstObject]
                             is:[[self valuesAt:[condition otherPath] object:read bindings:bindings] firstObject]];

        case ORMPlanAmong:
            var base = [condition otherPath] != nil ? [[self valuesAt:[condition otherPath] object:read bindings:bindings] firstObject] : read,
                reached = [self valuesAt:[ORMPlanPath pathFrom:nil keys:[condition trail] || []] object:ORMIsODataObject(base) ? base : nil bindings:@{}],
                value = [[self valuesAt:[condition path] object:read bindings:bindings] firstObject];

            for (var i = 0; i < reached.length; i++)
                if ([self object:reached[i] is:value])
                    return YES;

            return NO;

        case ORMPlanIsOf:
            return [self object:[[self valuesAt:[condition path] object:read bindings:bindings] firstObject] isOf:[condition entityName]];

        case ORMPlanMatches:
            if ([condition boundVariable] != nil)
            {
                if ([condition isOptional])
                    return YES;

                var members = [self membersMatching:condition object:read bindings:bindings];

                for (var i = 0; i < members.length; i++)
                {
                    var inner = [CPMutableDictionary dictionaryWithDictionary:bindings];

                    [inner setObject:members[i] forKey:[condition boundVariable]];

                    if ([condition operand] == nil || [self holds:[condition operand] object:read bindings:inner])
                        return YES;
                }

                return NO;
            }

            return [self matches:condition object:read bindings:bindings];

        /* Asking nothing. */
        case ORMPlanMaybe:
            return YES;
    }

    return NO;
}

/* Some, a count or an aggregate of the members meeting the condition's
   operand. */
- (BOOL)holdsOfMembers:(ORMPlanCondition)condition object:(ORMODataObject)read bindings:(CPDictionary)bindings
{
    var kind = [condition kind],
        kept = [],
        members = [self membersOf:condition object:read bindings:bindings];

    for (var i = 0; i < members.length; i++)
    {
        var inner = [CPMutableDictionary dictionaryWithDictionary:bindings];

        if ([condition variable] != nil)
            [inner setObject:members[i] forKey:[condition variable]];

        if ([condition operand] == nil || [self holds:[condition operand] object:read bindings:inner])
        {
            if (kind === ORMPlanExists)
                return YES;

            if (kind === ORMPlanAggregate)
            {
                var value = [[self valuesAt:[condition valuePath] object:read bindings:inner] firstObject];

                kept.push(value != nil ? value : [CPNull null]);
            }
            else
                kept.push(members[i]);
        }
    }

    if (kind === ORMPlanExists)
        return NO;

    if (kind === ORMPlanCount)
        return ORMJSONCompare(kept.length, [condition comparison], [condition number]);

    var present = [];

    for (var i = 0; i < kept.length; i++)
        if (kept[i] !== [CPNull null])
            present.push(kept[i]);

    var aggregate = present.length > 0 || [condition function] === @"sum" ? ORMJSONAggregate(present, [condition function]) : nil;

    return ORMJSONCompare(aggregate, [condition comparison], [[condition constant] JSONConstant]);
}

/* The ways the condition holds: the variables it binds, added to those
   bound. At the top, what does not bind is the filter's, and holds. */
- (CPArray)bindingsOf:(ORMPlanCondition)condition object:(ORMODataObject)read bindings:(CPDictionary)bindings top:(BOOL)top
{
    var kind = [condition kind],
        operands = [condition operands] || [];

    switch (kind)
    {
        case ORMPlanAnd:
            var ways = [bindings];

            for (var i = 0; i < operands.length; i++)
            {
                var next = [];

                for (var w = 0; w < ways.length; w++)
                    [next addObjectsFromArray:[self bindingsOf:operands[i] object:read bindings:ways[w] top:top]];

                if (next.length === 0)
                    return [];

                ways = next;
            }

            return ways;

        case ORMPlanOr:
            var alternatives = [];

            for (var i = 0; i < operands.length; i++)
                [alternatives addObjectsFromArray:[self bindingsOf:operands[i] object:read bindings:bindings top:top]];

            return alternatives;

        case ORMPlanExists:
        case ORMPlanMaybe:
            /* Binds nothing listed: the filter's. */
            if (top && ![self bindsListed:condition])
                return [bindings];

            var bound = [],
                members = [self membersOf:condition object:read bindings:bindings];

            for (var i = 0; i < members.length; i++)
            {
                var inner = [CPMutableDictionary dictionaryWithDictionary:bindings];

                if ([condition variable] != nil)
                    [inner setObject:members[i] forKey:[condition variable]];

                if ([condition operand] == nil)
                    bound.push(inner);
                else
                    [bound addObjectsFromArray:[self bindingsOf:[condition operand] object:read bindings:inner top:NO]];
            }

            if (kind === ORMPlanMaybe && bound.length === 0)
                return [bindings];

            /* The filter said there is one: what the answer lacks to say
               which is not this row's to leave out. */
            if (kind === ORMPlanExists && bound.length === 0 && top)
                return [bindings];

            return bound;

        case ORMPlanMatches:
            if ([condition boundVariable] == nil || (top && ![self bindsListed:condition] && [condition isOptional]))
                return top || [self holds:condition object:read bindings:bindings] ? [bindings] : [];

            /* Each joined object that matches, bound; or, optional, none. */
            var matched = [],
                joined = [self membersMatching:condition object:read bindings:bindings];

            for (var i = 0; i < joined.length; i++)
            {
                var inner = [CPMutableDictionary dictionaryWithDictionary:bindings];

                [inner setObject:joined[i] forKey:[condition boundVariable]];

                if ([condition operand] == nil)
                    matched.push(inner);
                else
                    [matched addObjectsFromArray:[self bindingsOf:[condition operand] object:read bindings:inner top:NO]];
            }

            return matched.length > 0 || ![condition isOptional] ? matched : [bindings];
    }

    return top || [self holds:condition object:read bindings:bindings] ? [bindings] : [];
}

/* The plan's rows of an object the service answers. */
- (CPArray)rowsOf:(Object)json
{
    var read = ORMODataObjectOf(json, _read),
        ways = [_plan condition] != nil ? [self bindingsOf:[_plan condition] object:read bindings:@{} top:YES] : [@{}];

    if (ways.length === 0)
        ways = [@{}];

    var rows = [],
        columns = [_plan columns] || [],
        valueAt = function(each, keys) { return [self firstValueAt:keys of:each]; };

    for (var w = 0; w < ways.length; w++)
    {
        var tuples = [[]];

        for (var c = 0; c < columns.length; c++)
        {
            var column = columns[c],
                next = [],
                /* Computed by the service: as it answers. */
                alias = [_computedAliases objectForKey:String(c)],
                values = nil;

            if (alias != nil)
            {
                var computed = ORMJSONOf(json, alias);

                values = [computed != nil ? computed : [CPNull null]];
            }
            else if ([column value] != nil)
            {
                var first = [self firstAt:[column value] object:read bindings:ways[w]];

                values = [first != nil ? first : [CPNull null]];
            }
            else
                values = [self valuesAt:[column valuePath] object:read bindings:ways[w]];

            for (var t = 0; t < tuples.length; t++)
                for (var v = 0; v < values.length; v++)
                {
                    var listed = [column valueOf:values[v] at:valueAt];

                    next.push(tuples[t].concat([ORMIsODataObject(listed) ? [listed json] : listed]));
                }

            tuples = next;
        }

        /* Each row a tuple, made once it has its values. */
        for (var t = 0; t < tuples.length; t++)
            rows.push([ORMTuple tupleWithValues:tuples[t]]);
    }

    return rows;
}

/* The first value at the keys from an object (a column's identifying
   part). */
- (id)firstValueAt:(CPArray)keys of:(id)object
{
    return [[self valuesAt:[ORMPlanPath pathFrom:nil keys:keys] object:object bindings:@{}] firstObject];
}

@end

/* What -along:from:index:then: makes of what it reaches: an object the
   same as another (by the entity's key), or a value equal to one. */
var ORMODataThenIs = 0,
    ORMODataThenEquals = 1;

@implementation ORMQueryOData : CPObject
{
    ORMQueryPlan        _plan           @accessors(readonly, getter=plan);
    /* The entity whose objects are the results; nil when the plan reads
       none. */
    CPString            _entityName     @accessors(readonly, getter=entityName);
    /* Its entity set, cast to its type when that is derived in the set. */
    CPString            _collectionPath @accessors(readonly, getter=collectionPath);
    /* $filter, $select, $expand and $orderby. */
    ODataQueryOptions   _options        @accessors(readonly, getter=options);
    ODataExpression     _filter         @accessors(readonly, getter=filter);

    CPManagedObjectModel _managed;
    ODataPropertyMapper _mapper;
    CPEntityDescription _read;
    CPArray             _notes;
    CPArray             _joins;
    CPArray             _pageJoins;
    /* Each column's wire path, its identifier's at the end. */
    CPArray             _columnWire;
    /* The first error a builder gave: the request is not made. */
    CPError             _error;
    ORMODataRows        _rows;
    /* The plan's conditions the filter cannot say, checked on the
       answers. */
    CPArray             _checks;
    /* Each variable bound where the lowering is, to what it ranges over,
       and the name it is written as ($this in a count's filter). */
    CPDictionary        _bound;
    CPDictionary        _written;
    /* How many lambdas and counts enclose where the lowering is: inside
       one, the object read is written $it. */
    int                 _depth;
    int                 _variables;
    CPDictionary        _bags;
    /* A bag read for each page's groups: [the group's path here, its wire
       path in the bag], by its name. */
    CPDictionary        _bagScopes;
    CPArray             _wholeJoins;
    /* The aggregates the service computes ($apply), by the bag's name and
       the function ("bag1.sum"): { bag, collection, filter (nil for none),
       group (its wire path), groupPath (here), aggregate, entity }. */
    CPDictionary        _bagApplies;
    /* The bags whose rows are read: an aggregate of them the service does
       not compute. */
    CPArray             _bagRows;
    /* The collections read for each page's owners, not expanded. */
    CPArray             _grafts;
    /* A union's: a request for each variant. */
    CPArray             _variants;
}

/* The plan as requests to the service of the Core Data model: nil, and
   why, when a name the plan reaches is one ODataKit refuses. */
+ (ORMQueryOData)requestForPlan:(ORMQueryPlan)plan model:(CPManagedObjectModel)model error:(@ref)error
{
    if ([[plan variants] count] > 0)
        return [self requestForUnion:plan model:model error:error];

    var request = [[self alloc] init];

    request._plan = plan;
    request._managed = model;
    request._mapper = [[ODataPropertyMapper alloc] init];
    request._notes = ([plan notes] || []).slice();
    request._joins = [];
    request._pageJoins = [];
    request._grafts = [];
    request._columnWire = [];
    request._bound = @{};
    request._written = @{};
    request._checks = [];
    request._bags = @{};
    request._bagScopes = @{};
    request._wholeJoins = [];
    request._bagApplies = @{};
    request._bagRows = [];
    request._depth = 0;
    request._variables = 0;
    [request lower];

    if (request._error != nil)
    {
        if (error)
            @deref(error) = request._error;

        return nil;
    }

    return request;
}

/* A union (-[ORMQueryPlan variants]): a request for each variant, their
   rows put together as the interpreter puts them (ORMUnionReader). */
+ (ORMQueryOData)requestForUnion:(ORMQueryPlan)plan model:(CPManagedObjectModel)model error:(@ref)error
{
    var request = [[self alloc] init],
        variants = [],
        planVariants = [plan variants];

    request._plan = plan;
    request._managed = model;
    request._entityName = [plan entityName];
    request._notes = ([plan notes] || []).slice();

    for (var i = 0; i < planVariants.length; i++)
    {
        var each = [self requestForPlan:planVariants[i] model:model error:error];

        if (each == nil)
            return nil;

        var notes = [each notes];

        for (var n = 0; n < notes.length; n++)
            [request note:notes[n]];

        variants.push(each);
    }

    request._variants = variants;

    return request;
}

- (void)fail:(CPError)error
{
    if (_error == nil)
        _error = error || ORMODataError(@"The request could not be built.");
}

/* Whether a request's objects are found by its filter alone: what a join
   takes of its plan is the filter and the options, so a join within it, a
   check on the answers or a bag would be lost. */
- (BOOL)readByFilterAlone
{
    return _joins.length === 0 && _pageJoins.length === 0 && _wholeJoins.length === 0 && _checks.length === 0 && [_bags count] === 0;
}

/* A join's request, refused (the request then not made) when its objects
   take more than its filter to find. */
- (BOOL)takes:(ORMQueryOData)joined
{
    if ([joined readByFilterAlone])
        return YES;

    [self fail:ORMODataError(@"The join with " + ([joined readEntity] != nil ? [[joined readEntity] name] : @"another entity")
        + @" has a join, a bag or a condition of its own that its filter cannot say: not read over OData yet.")];

    return NO;
}

- (void)note:(CPString)text
{
    if (![_notes containsObject:text])
        _notes.push(text);
}

/* The plan's notes, and what OData could not say. */
- (CPArray)notes
{
    return _notes.slice();
}

/* The requests to make first, each a join of this one's. */
- (CPArray)joins
{
    return (_joins || []).slice();
}

/* The joins asked for page by page: a join among the plan's conditions
   (not under a not, an or or a some), uncorrelated, or correlated by the
   joined objects' parts equal to the object read's. Each a request whose
   filter -cursorWithTransport:serviceRoot: adds the page's values to. */
- (CPArray)pageJoins
{
    return (_pageJoins || []).slice();
}

/* The correlated joins no page join says (under a not, an or or a
   lambda): the joined objects read whole once, filtered by what does not
   depend on the object read, and the conditions they are in checked on
   the answers. */
- (CPArray)wholeJoins
{
    return (_wholeJoins || []).slice();
}

- (CPDictionary)answers
{
    return [_rows answers];
}

- (void)setAnswers:(CPDictionary)answers
{
    [_rows setAnswers:answers];
}

/* Whether the join depends on each object read. */
- (BOOL)correlated:(ORMPlanCondition)condition
{
    return [condition kind] === ORMPlanMatches
        && ([condition variable] != nil || [condition boundVariable] != nil || [[[[condition plan] condition] freeVariables] count] > 0);
}

/* A condition's conjuncts. */
var ORMODataConjuncts = function(condition)
{
    if (condition == nil)
        return [];

    return [condition kind] === ORMPlanAnd ? [condition operands] : [condition];
};

/* All of the conditions: nil for none, the one, or their and. */
var ORMODataAllOf = function(conditions)
{
    if (conditions.length === 0)
        return nil;

    return conditions.length === 1 ? conditions[0] : [ORMPlanCondition all:conditions];
};

/* A request reading whole each correlated join in the condition. */
- (void)requestWholeJoinsOf:(ORMPlanCondition)condition
{
    if (condition == nil)
        return;

    var operands = [condition operands] || [];

    for (var i = 0; i < operands.length; i++)
        [self requestWholeJoinsOf:operands[i]];

    [self requestWholeJoinsOf:[condition operand]];

    var name = [[condition definition] name];

    if (![self correlated:condition] || name == nil || [[_wholeJoins valueForKey:@"name"] containsObject:name])
        return;

    var theirEntity = [self entityNamed:[[condition plan] entityName]],
        joinedCondition = [[condition plan] condition],
        conjuncts = ORMODataConjuncts(joinedCondition),
        rest = [];

    for (var i = 0; i < conjuncts.length; i++)
        if (!([[conjuncts[i] freeVariables] count] > 0))
            rest.push(conjuncts[i]);

    var error = nil,
        joined = [ORMQueryOData requestForPlan:[ORMQueryPlan planReading:[[condition plan] entityName] where:ORMODataAllOf(rest)
                                                                 columns:[] sorts:[] notes:[]]
                                         model:_managed error:@ref(error)];

    if (joined == nil || theirEntity == nil)
        return [self fail:error];

    if (![self takes:joined])
        return;

    var joinedNotes = [joined notes];

    for (var i = 0; i < joinedNotes.length; i++)
        [self note:joinedNotes[i]];

    /* The joined objects with what the pairs and the condition read of
       them. */
    var paths = [[ORMODataRows alloc] initWithPlan:nil read:theirEntity mapper:_mapper],
        read = [paths pathsOf:joinedCondition from:nil].slice(),
        pairs = [condition pairs] || [];

    for (var i = 0; i < pairs.length; i++)
        read.push([pairs[i][1] keys]);

    if ([condition boundVariable] != nil)
    {
        /* A join that binds: what is asked of the objects it binds, and
           what the columns list of them, or of what is bound from them. */
        var bound = [CPMutableDictionary dictionaryWithObject:[] forKey:[condition boundVariable]],
            columns = [_plan columns] || [];

        [[condition operand] addVariableKeysTo:bound];
        [paths collect:[condition operand] bound:bound into:read top:NO];

        for (var c = 0; c < columns.length; c++)
        {
            var column = columns[c],
                base = [[column path] variable] != nil ? [bound objectForKey:[[column path] variable]] : nil,
                value = [column valuePath];

            if (base != nil && value != nil)
                read.push(base.concat([value keys]));

            var parts = base != nil ? [column identifierParts] || [] : [];

            for (var p = 0; p < parts.length; p++)
                read.push(base.concat([[column path] keys], parts[p]));
        }
    }

    var level = [ORMODataLevel levelOf:theirEntity],
        options = [[ODataMutableQueryOptions alloc] init];

    [self need:read from:theirEntity into:level];

    if (![self level:level into:options])
        return;

    [options setFilter:[joined filter]];

    var join = [[ORMQueryODataJoin alloc] init];

    [join setName:name];
    [join setEntityName:[[condition plan] entityName]];
    [join setCollectionPath:[joined collectionPath]];
    [join setOptions:options];
    [join setMapper:_mapper];
    [join setEntity:theirEntity];
    [join setOuter:[condition variable]];
    [join setCheck:joinedCondition];

    /* Narrowed to each page's values, where they are the object read's: a
       part that is an entity, by its key. */
    var scope = [];

    for (var i = 0; i < pairs.length; i++)
    {
        var end = nil,
            theirs = [self wirePathFor:[pairs[i][1] keys] from:theirEntity entity:@ref(end)];

        if ([pairs[i][0] variable] != nil || theirs == nil)
        {
            scope = nil;
            break;
        }

        if (end == nil)
        {
            scope.push([pairs[i][0], [CPNull null], theirs]);
            continue;
        }

        var key = [self keyOf:end];

        for (var k = 0; k < key.length; k++)
            scope.push([pairs[i][0], key[k], theirs.concat([key[k]])]);
    }

    [join setPageScope:[scope count] > 0 ? scope : nil];
    _wholeJoins.push(join);
}

/* An expression of all the parts with the connective: nil for none; the
   error said where one cannot be made. */
var ORMODataJoined = function(left, connective, right, error)
{
    return left != nil ? [ODataExpression binary:connective left:left right:right error:error] : right;
};

/* What narrows the join's objects to the page's values: theirs one of the
   page's tuples. nil for a join read whole, or a page with none (no
   error). */
- (ODataExpression)join:(ORMQueryODataJoin)join filterFor:(CPArray)page error:(@ref)error
{
    var tuples = [],
        seen = {},
        scope = [join pageScope] || [];

    for (var j = 0; j < page.length; j++)
    {
        var read = ORMODataObjectOf(page[j], _read),
            tuple = [];

        for (var p = 0; p < scope.length; p++)
        {
            var value = [[_rows valuesAt:scope[p][0] object:read bindings:@{}] firstObject];

            if (scope[p][1] !== [CPNull null])
                value = ORMIsODataObject(value) ? ORMJSONOf([value json], scope[p][1]) : nil;

            /* Equal to none. */
            if (value == nil || value === [CPNull null])
            {
                tuple = nil;
                break;
            }

            tuple.push(value);
        }

        if (tuple != nil && !seen.hasOwnProperty(ORMTupleKeyOf(tuple)))
        {
            seen[ORMTupleKeyOf(tuple)] = YES;
            tuples.push(tuple);
        }
    }

    var any = nil;

    for (var t = 0; t < tuples.length; t++)
    {
        var all = nil;

        for (var i = 0; i < tuples[t].length; i++)
        {
            var wire = scope[i][2],
                path = [ODataExpression memberPath:wire of:nil error:error],
                equal = path != nil ? [ODataExpression binary:@"eq" left:path right:ORMLiteralAt(tuples[t][i], wire, [join entity], _mapper) error:error]
                                    : nil;

            all = equal == nil ? nil : ORMODataJoined(all, @"and", equal, error);

            if (all == nil)
                return nil;
        }

        any = ORMODataJoined(any, @"or", all, error);

        if (any == nil)
            return nil;
    }

    return any;
}

/* The bags the plan's aggregates are of, each a request of its own, by
   its name: read whole once, before the first page, and the aggregates
   worked out of its rows. */
- (CPDictionary)bags
{
    return [_bags copy] || @{};
}

/* The bags the service aggregates. */
- (CPDictionary)bagApplies
{
    return [_bagApplies copy] || @{};
}

/* Every bag's name. */
- (CPArray)bagNames
{
    return (_bagRows || []).concat([_bagApplies allKeys] || []).sort();
}

/* The bag's rows read from now on: the service refused to aggregate it. */
- (void)readBagRows:(CPString)name
{
    [_bagApplies removeObjectForKey:name];
    [_rows setAppliedBags:[_bagApplies allKeys]];
}

/* The name of a bag's, or of an aggregate's of it ("bag1.sum"). */
var ORMODataBagOf = function(name)
{
    var dot = name.indexOf(".");

    return dot !== -1 ? name.substring(0, dot) : name;
};

/* The request for the bag's rows, by its name or an aggregate's of it. */
- (ORMQueryOData)rowRequestOf:(CPString)name
{
    /* "bag1.sum": bag1's rows, where the service refused it. */
    return [_bags objectForKey:ORMODataBagOf(name)];
}

/* The wire path of the bag's group column, where a page's groups say
   which of its rows the page needs: the group reached through to-ones
   from the object read, here and in the bag, by its identifier. */
- (CPArray)wireOfGroup:(ORMPlanValue)value in:(ORMQueryOData)request
{
    var columns = [[[value bag] plan] columns],
        index = [[columns valueForKey:@"nodeId"] indexOfObject:[value groupColumn] || @""],
        column = index !== CPNotFound ? columns[index] : nil;

    if (column == nil || [[column path] variable] != nil || [column identifierKey] == nil || [[value groupPath] variable] != nil)
        return nil;

    var at = [self entityNamed:[[[value bag] plan] entityName]],
        trail = [column trail] || [];

    for (var i = 0; i < trail.length; i++)
    {
        var property = [[at propertiesByName] objectForKey:trail[i]];

        if (![property isKindOfClass:[CPRelationshipDescription class]] || [property isToMany])
            return nil;

        at = [property destinationEntity];
    }

    return [request columnWire][index];
}

/* Each part of the seek's order, as a wire path; nil where one is not a
   value a literal says as the service compares it (a date, a GUID). */
- (CPArray)seekWire
{
    var seek = [self seekOrder],
        wires = [],
        plain = [CPInteger16AttributeType, CPInteger32AttributeType, CPInteger64AttributeType, CPDecimalAttributeType,
                 CPDoubleAttributeType, CPFloatAttributeType, CPStringAttributeType, CPBooleanAttributeType],
        order = seek != nil ? [seek order] : [];

    for (var i = 0; i < order.length; i++)
    {
        var at = _read,
            attribute = nil,
            keys = order[i][0];

        for (var k = 0; k < keys.length; k++)
        {
            var property = [[at propertiesByName] objectForKey:keys[k]];

            if ([property isKindOfClass:[CPRelationshipDescription class]] && ![property isToMany])
                at = [property destinationEntity];
            else
                attribute = [property isKindOfClass:[CPAttributeDescription class]] ? property : nil;
        }

        var wire = [self wirePathFor:keys from:_read entity:nil];

        if (attribute == nil || wire == nil || plain.indexOf([attribute attributeType]) === -1)
            return nil;

        wires.push(wire);
    }

    return wires.length > 0 ? wires : nil;
}

- (ORMSeek)seekOrder
{
    if (_read == nil)
        return nil;

    var sorts = [],
        planSorts = [_plan sorts] || [];

    for (var i = 0; i < planSorts.length; i++)
        sorts.push([[[planSorts[i] path] keys], [planSorts[i] ascending]]);

    return [ORMSeek seekWithSorts:sorts key:[self keyNames] entity:_read];
}

- (CPArray)keyNames
{
    return ([[_mapper keyAttributesForEntity:_read] valueForKey:@"name"] || []).slice().sort();
}

/* Whether equal rows come one after another, in the order pages are read
   in. */
- (BOOL)rowsInOrder
{
    var seek = [self seek],
        order = [],
        parts = seek != nil ? [seek order] : [];

    for (var i = 0; i < parts.length; i++)
        order.push(parts[i][0]);

    if (seek == nil)
    {
        var sorts = [_plan sorts] || [];

        for (var i = 0; i < sorts.length; i++)
            order.push([[sorts[i] path] keys]);
    }

    return [_plan rowsFollowOrder:order key:seek != nil ? [self keyNames] : nil];
}

/* The order pages are read in, and how one starts after the last (nil: by
   offset). */
- (ORMSeek)seek
{
    return [self seekWire] != nil ? [self seekOrder] : nil;
}

/* Whether the bag is read for each page's groups. */
- (BOOL)scopesBag:(CPString)name
{
    return [self scopeOfBag:name] != nil;
}

/* What narrows a bag, or an aggregate the service computes, to a page's
   groups: [the group's path here, its wire path in what is read]. */
- (CPArray)scopeOfBag:(CPString)name
{
    var applied = [_bagApplies objectForKey:name];

    if (applied != nil)
    {
        var groupPath = [applied objectForKey:@"groupPath"];

        return [groupPath variable] == nil ? [groupPath, [applied objectForKey:@"group"]] : nil;
    }

    return [_bagScopes objectForKey:ORMODataBagOf(name)];
}

/* What narrows the bag to the page's groups: its group column one of
   theirs. nil for a bag read whole, or a page with no group (no error). */
- (ODataExpression)bag:(CPString)name filterFor:(CPArray)page error:(@ref)error
{
    var scope = [self scopeOfBag:name];

    if (scope == nil)
        return nil;

    var groups = [],
        seen = {},
        bag = ORMODataBagOf(name);

    for (var j = 0; j < page.length; j++)
    {
        var values = [_rows valuesAt:scope[0] object:ORMODataObjectOf(page[j], _read) bindings:@{}];

        for (var v = 0; v < values.length; v++)
        {
            var group = values[v],
                key = ORMTupleKeyOf(group);

            /* A partition windowed on an earlier page: not again. */
            if (group !== [CPNull null] && ![_rows hasWindowsOfBag:bag group:group] && !seen.hasOwnProperty(key))
            {
                seen[key] = YES;
                groups.push(group);
            }
        }
    }

    var any = nil,
        entity = [[_bagApplies objectForKey:name] objectForKey:@"entity"] || [[self rowRequestOf:name] readEntity];

    for (var g = 0; g < groups.length; g++)
    {
        var path = [ODataExpression memberPath:scope[1] of:nil error:error],
            equal = path != nil ? [ODataExpression binary:@"eq" left:path right:ORMLiteralAt(groups[g], scope[1], entity, _mapper) error:error]
                                : nil;

        if (equal == nil)
            return nil;

        any = ORMODataJoined(any, @"or", equal, error);

        if (any == nil)
            return nil;
    }

    return any;
}

#pragma mark Bags the service aggregates

/* The bag aggregated by the service, where it can be ($apply): a bag of the
   object read, of a member of one of its to-many relationships (each tuple
   the object, the member, and the member's value aggregated), for a sum, a
   greatest, a least, an average or a count. Its condition, as the member
   sees it, is a request for the members, whose filter the aggregation
   filters by, grouped by the object, through the member's inverse. NO
   where it cannot be: its rows are read. */
- (BOOL)applyBagOf:(ORMPlanValue)value
{
    if ([_bagApplies objectForKey:[[value bag] name] + "." + [value function]] != nil)
        return YES;

    var methods = @{ @"sum": @"sum", @"max": @"max", @"min": @"min", @"average": @"average", @"count": @"$count" },
        method = [methods objectForKey:[value function] || @""],
        plan = [[value bag] plan],
        group = [plan columnOfNode:[value groupColumn] || @""],
        of = [plan columnOfNode:[value column] || @""],
        read = [self entityNamed:[plan entityName]];

    if (method == nil || [[value alsoColumns] count] > 0 || [value windowColumn] != nil || group == nil || [[group path] variable] != nil
        || [[[group path] steps] count] > 0 || [group identifierKey] == nil || [[of path] variable] == nil || read == nil
        || [[plan definitions] count] > 0)
        return NO;

    /* The some that binds the member, from the object read. */
    var variable = [[of path] variable],
        conjuncts = ORMODataConjuncts([plan condition]),
        binding = nil;

    for (var i = 0; i < conjuncts.length; i++)
        binding = [conjuncts[i] kind] === ORMPlanExists && [conjuncts[i] variable] === variable ? conjuncts[i] : binding;

    var bindingSteps = binding != nil ? [[binding path] steps] || [] : [],
        relationship = bindingSteps.length === 1 && [[binding path] variable] == nil
            ? [[read relationshipsByName] objectForKey:[bindingSteps[0] key] || @""] : nil,
        inverse = [relationship inverseRelationship];

    if (![relationship isToMany] || inverse == nil || [inverse isToMany])
        return NO;

    /* What else is listed is of the member, as the aggregate counts it:
       each member once. */
    var columns = [plan columns] || [];

    for (var i = 0; i < columns.length; i++)
        if (columns[i] !== group && [[columns[i] path] variable] !== variable)
            return NO;

    var ok = YES,
        member = [];

    for (var i = 0; i < conjuncts.length; i++)
    {
        var seen = conjuncts[i] === binding ? [[conjuncts[i] operand] conditionOfMember:variable inverse:[inverse name] ok:@ref(ok)]
                                            : [conjuncts[i] conditionOfMember:variable inverse:[inverse name] ok:@ref(ok)];

        if (seen != nil)
            member.push(seen);
    }

    if (!ok)
        return NO;

    var entity = [relationship destinationEntity],
        members = [ORMQueryPlan planReading:[entity name] where:ORMODataAllOf(member) columns:[] sorts:[] notes:[]],
        error = nil,
        request = [ORMQueryOData requestForPlan:members model:_managed error:@ref(error)];

    if (request == nil || [[request notes] count] > 0 || [[request joins] count] > 0 || [[request wholeJoins] count] > 0
        || [[request bagNames] count] > 0 || request._checks.length > 0)
        return NO;

    /* What is aggregated, from the member; what it is grouped by, the
       object's identifier through the inverse. The member's own attribute,
       as ODataKit's service aggregates (Core Data aggregates no key path
       through a to-one); an object, by its identifier, is read. */
    if ([[of identifierParts] count] > 0 || [of identifierKey] != nil || [[[of path] keys] count] > 1)
        return NO;

    var keys = [[of path] keys] || [],
        wire = keys.length > 0 ? [request wirePathFor:keys from:entity entity:nil] : nil,
        identifier = [[read propertiesByName] objectForKey:[group identifierKey]];

    if ((method !== @"$count" && wire == nil) || identifier == nil)
        return NO;

    var aggregate = method === @"$count"
        ? [ODataAggregate aggregateOfPath:nil method:nil alias:@"Value" error:@ref(error)]
        : [ODataAggregate aggregateOfPath:wire method:method alias:@"Value" error:@ref(error)];

    if (aggregate == nil)
        return NO;

    var applied = @{ @"collection": [_mapper collectionPathForEntity:entity], @"group": [[self wireOf:inverse], [self wireOf:identifier]],
                     @"aggregate": aggregate, @"entity": entity };

    if ([request filter] != nil)
        [applied setObject:[request filter] forKey:@"filter"];

    [applied setObject:[value groupPath] forKey:@"groupPath"];
    [applied setObject:[[value bag] name] forKey:@"bag"];
    [_bagApplies setObject:applied forKey:[[value bag] name] + "." + [value function]];

    return YES;
}

/* The $apply that aggregates the bag, its groups among the page's where
   one is given: filter, then group. */
- (CPArray)applyOfBag:(CPString)name scope:(ODataExpression)scope error:(@ref)error
{
    var applied = [_bagApplies objectForKey:name],
        filter = [applied objectForKey:@"filter"];

    if (scope != nil)
        filter = ORMODataJoined(filter, @"and", scope, error);

    var transformations = [];

    if (filter != nil)
        transformations.push([ODataApplyTransformation filterWithExpression:filter]);

    var grouped = [ODataApplyTransformation groupByPaths:[[applied objectForKey:@"group"]] aggregates:[[applied objectForKey:@"aggregate"]]
                                                   error:error];

    if (grouped == nil)
        return nil;

    transformations.push(grouped);

    return transformations;
}

/* A request for each bag an aggregate in the condition is of. */
- (void)requestBagsOf:(ORMPlanCondition)condition
{
    if (condition == nil)
        return;

    var values = [],
        pending = [[condition left], [condition right]];

    while (pending.length > 0)
    {
        var value = pending.pop();

        if (value != nil)
        {
            values.push(value);
            [pending addObjectsFromArray:[value operands] || []];
        }
    }

    for (var i = 0; i < values.length; i++)
    {
        var bag = [values[i] bag];

        if (bag == nil)
            continue;

        /* Aggregated by the service where it can be; else its rows read. The
           request for them is made either way, for where the service
           refuses. */
        if (![self applyBagOf:values[i]] && ![_bagRows containsObject:[bag name]])
            _bagRows.push([bag name]);

        if ([_bags objectForKey:[bag name]] != nil)
            continue;

        var error = nil,
            request = [ORMQueryOData requestForPlan:[bag plan] model:_managed error:@ref(error)];

        if (request == nil)
            return [self fail:error];

        var notes = [request notes];

        for (var n = 0; n < notes.length; n++)
            [self note:[bag name] + ": " + notes[n]];

        [_bags setObject:request forKey:[bag name]];

        var wire = [self wireOfGroup:values[i] in:request];

        if (wire != nil)
            [_bagScopes setObject:[[values[i] groupPath], wire] forKey:[bag name]];
    }

    var operands = [condition operands] || [];

    for (var i = 0; i < operands.length; i++)
        [self requestBagsOf:operands[i]];

    [self requestBagsOf:[condition operand]];
}

- (BOOL)isComplete
{
    for (var i = 0; i < [_variants count]; i++)
        if (![_variants[i] isComplete])
            return NO;

    return _entityName != nil && _notes.length === 0;
}

#pragma mark Names

- (CPString)wireOf:(CPPropertyDescription)property
{
    return [property isKindOfClass:[CPRelationshipDescription class]]
        ? [_mapper propertyForRelationship:property]
        : [_mapper propertyForAttribute:property];
}

/* An entity's key attributes, in the order of their names. */
- (CPArray)keyAttributesOf:(CPEntityDescription)entity
{
    var key = entity != nil ? ([_mapper keyAttributesForEntity:entity] || []).slice() : [];

    return key.sort(function(a, b) { return [[a name] compare:[b name]]; });
}

/* The wire names of the attributes the service keys the entity by, in the
   order of their names. */
- (CPArray)keyOf:(CPEntityDescription)entity
{
    var key = [self keyAttributesOf:entity],
        names = [];

    for (var i = 0; i < key.length; i++)
        names.push([_mapper propertyForAttribute:key[i]]);

    return names;
}

- (CPEntityDescription)entityNamed:(CPString)name
{
    var entity = name != nil ? [[_managed entitiesByName] objectForKey:name] : nil;

    if (entity == nil)
        [self fail:ORMODataError(@"The plan names " + ORMPlanSaid(name) + @", which the model has no entity of.")];

    return entity;
}

#pragma mark Paths

/* The path as the filter says it, and the entity it reaches (nil: a
   value). */
- (ODataExpression)expressionFor:(ORMPlanPath)path entity:(@ref)reached
{
    var error = nil,
        at = [path variable] != nil ? [_bound objectForKey:[path variable]] : _read,
        expression = nil;

    if ([path variable] != nil)
        expression = [ODataExpression variable:[_written objectForKey:[path variable]] || [path variable] error:@ref(error)];
    else if (_depth > 0)
        expression = [ODataExpression variable:@"$it" error:@ref(error)];

    if (([path variable] != nil || _depth > 0) && expression == nil)
    {
        [self fail:error];

        return nil;
    }

    var steps = [path steps] || [];

    for (var i = 0; i < steps.length; i++)
    {
        var step = steps[i];

        if ([step entityName] != nil)
        {
            at = [self entityNamed:[step entityName]];

            var type = at != nil ? [_mapper qualifiedTypeForEntity:at] : nil;

            expression = type != nil ? [ODataExpression cast:type of:expression error:@ref(error)] : nil;
        }
        else
        {
            var property = [[at propertiesByName] objectForKey:[step key]];

            if (property == nil)
            {
                [self fail:ORMODataError((at != nil ? [at name] : @"A value") + @" has no property " + [step key] + @".")];

                return nil;
            }

            expression = [ODataExpression member:[self wireOf:property] of:expression error:@ref(error)];
            at = [property isKindOfClass:[CPRelationshipDescription class]] ? [property destinationEntity] : nil;
        }

        if (expression == nil)
        {
            [self fail:error];

            return nil;
        }
    }

    if (reached)
        @deref(reached) = at;

    return expression || [ODataExpression variable:@"$it" error:nil];
}

/* The wire names along a path from the object read, and the entity it
   reaches. */
- (CPArray)wirePathFor:(CPArray)keys from:(CPEntityDescription)start entity:(@ref)reached
{
    var names = [],
        at = start;

    for (var i = 0; i < keys.length; i++)
    {
        var property = [at orm_propertyNamed:keys[i] ofSubentity:nil];

        if (property == nil)
        {
            [self fail:ORMODataError((at != nil ? [at name] : @"A value") + @" has no property " + keys[i] + @".")];

            return nil;
        }

        names.push([self wireOf:property]);
        at = [property isKindOfClass:[CPRelationshipDescription class]] ? [property destinationEntity] : nil;
    }

    if (reached)
        @deref(reached) = at;

    return names;
}

- (ODataExpression)literal:(ORMPlanValue)value
{
    var type = [value attributeType] || @"",
        text = [value text] || @"";

    if ((type.indexOf("Integer") === 0 || [@"Decimal", @"Double", @"Float"].indexOf(type) !== -1) && ORMIsNumber(text))
    {
        var number = [ODataExpression literalWithText:text];

        if ([number kind] === ODataExpressionLiteral)
            return number;
    }

    if (type === @"Boolean")
    {
        var lower = text.toLowerCase();

        if ([@"true", @"yes", @"1"].indexOf(lower) !== -1)
            return [ODataExpression literalWithValue:YES];

        if ([@"false", @"no", @"0"].indexOf(lower) !== -1)
            return [ODataExpression literalWithValue:NO];
    }

    if (type === @"Date")
    {
        /* Read as one literal, and taken only if it is a date. */
        var date = [ODataExpression literalWithText:text];

        if ([date kind] === ODataExpressionLiteral && ([date literalType] === @"Edm.Date" || [date literalType] === @"Edm.DateTimeOffset"))
            return date;
    }

    return [ODataExpression literalWithValue:text];
}

- (ODataExpression)value:(ORMPlanValue)value
{
    if ([value operands] != nil)
    {
        /* Arithmetic, as $filter says it. */
        var op = [@{ @"add": @"add", @"subtract": @"sub", @"multiply": @"mul" } objectForKey:[value function]],
            first = [self value:[[value operands] firstObject]];

        if ([value function] === @"negate")
        {
            var error = nil,
                made = first != nil ? [ODataExpression unary:@"-" operand:first error:@ref(error)] : nil;

            if (first != nil && made == nil)
                [self fail:error];

            return made;
        }

        return op != nil ? [self binary:op left:first right:[self value:[[value operands] lastObject]]] : nil;
    }

    return [value path] != nil ? [self expressionFor:[value path] entity:nil] : [self literal:value];
}

#pragma mark Conditions

- (ODataExpression)binary:(CPString)op left:(ODataExpression)left right:(ODataExpression)right
{
    if (left == nil || right == nil)
        return nil;

    var error = nil,
        made = [ODataExpression binary:op left:left right:right error:@ref(error)];

    if (made == nil)
        [self fail:error];

    return made;
}

- (ODataExpression)not:(ODataExpression)operand
{
    if (operand == nil)
        return nil;

    var error = nil,
        made = [ODataExpression unary:@"not" operand:operand error:@ref(error)];

    if (made == nil)
        [self fail:error];

    return made;
}

- (ODataExpression)all:(CPArray)parts connective:(CPString)connective
{
    var combined = nil;

    for (var i = 0; i < parts.length; i++)
        combined = combined != nil ? [self binary:connective left:combined right:parts[i]] : parts[i];

    return combined;
}

/* Two objects one: their keys equal. */
- (ODataExpression)object:(ODataExpression)left is:(ODataExpression)right entity:(CPEntityDescription)entity
{
    var key = [self keyOf:entity];

    if (key.length === 0)
    {
        [self note:[entity name] + @" has no key in OData: the mapping does not serve it."];

        return nil;
    }

    var parts = [];

    for (var i = 0; i < key.length; i++)
    {
        var error = nil,
            ours = [ODataExpression member:key[i] of:left error:@ref(error)],
            theirs = ours != nil ? [ODataExpression member:key[i] of:right error:@ref(error)] : nil;

        if (theirs == nil)
        {
            [self fail:error];

            return nil;
        }

        parts.push([self binary:@"eq" left:ours right:theirs]);
    }

    return [self all:parts connective:@"and"];
}

/* A lambda over the collection: any(), or any of its members, bound to the
   variable, meeting the condition. */
- (ODataExpression)any:(ORMPlanPath)collection variable:(CPString)variable where:(ORMPlanCondition)condition
{
    var member = nil,
        of = [self expressionFor:collection entity:@ref(member)];

    if (of == nil)
        return nil;

    var body = nil;

    if (condition != nil)
    {
        [_bound setObject:member forKey:variable];
        _depth++;
        body = [self lower:condition];
        _depth--;
        [_bound removeObjectForKey:variable];

        if (body == nil)
            return nil;
    }

    var error = nil,
        made = [ODataExpression lambda:@"any" of:of variable:body != nil ? variable : nil body:body error:@ref(error)];

    if (made == nil)
        [self fail:error];

    return made;
}

/* The object is among those the trail reaches from the object read: back
   from it along the inverses, to $it, which a store says without a
   subquery inside a subquery; else forward from $it. */
- (ODataExpression)among:(ORMPlanPath)path trail:(CPArray)trail
{
    var entity = nil,
        place = [self expressionFor:path entity:@ref(entity)];

    if (place == nil)
        return nil;

    var inverses = [],
        at = _read,
        back = entity != nil;

    trail = trail || [];

    for (var i = 0; i < trail.length; i++)
    {
        var relationship = [[at relationshipsByName] objectForKey:trail[i]];

        if ([relationship inverseRelationship] == nil)
        {
            back = NO;
            break;
        }

        inverses.unshift([relationship inverseRelationship]);
        at = [relationship destinationEntity];
    }

    var error = nil,
        it = [ODataExpression variable:@"$it" error:@ref(error)];

    if (back)
        return [self along:inverses from:place index:0 then:[ORMODataThenIs, it, _read]];

    var properties = [];

    at = _read;

    for (var i = 0; i < trail.length; i++)
    {
        var property = [[at propertiesByName] objectForKey:trail[i]];

        if (property == nil)
        {
            [self fail:ORMODataError([at name] + @" has no property " + trail[i] + @".")];

            return nil;
        }

        properties.push(property);
        at = [property isKindOfClass:[CPRelationshipDescription class]] ? [property destinationEntity] : nil;
    }

    return [self along:properties from:it index:0 then:entity != nil ? [ORMODataThenIs, place, entity] : [ORMODataThenEquals, place]];
}

/* What is said of what the properties reach: [ORMODataThenIs, the other
   object, its entity], the same object; [ORMODataThenEquals, the value],
   an equal value. */
- (ODataExpression)reached:(ODataExpression)reached then:(CPArray)then
{
    if (then[0] === ORMODataThenIs)
        return [self object:reached is:then[1] entity:then[2]];

    return [self binary:@"eq" left:reached right:then[1]];
}

/* Along the properties from the expression, a lambda for each to-many. */
- (ODataExpression)along:(CPArray)properties from:(ODataExpression)from index:(int)index then:(CPArray)then
{
    if (index === properties.length)
        return [self reached:from then:then];

    var property = properties[index],
        error = nil,
        next = [ODataExpression member:[self wireOf:property] of:from error:@ref(error)];

    if (next == nil)
    {
        [self fail:error];

        return nil;
    }

    if ([property isKindOfClass:[CPRelationshipDescription class]] && [property isToMany])
    {
        _variables++;

        var variable = @"y" + _variables,
            member = [ODataExpression variable:variable error:@ref(error)],
            body = member != nil ? [self along:properties from:member index:index + 1 then:then] : nil,
            made = body != nil ? [ODataExpression lambda:@"any" of:next variable:variable body:body error:@ref(error)] : nil;

        if (made == nil)
            [self fail:error];

        return made;
    }

    return [self along:properties from:next index:index + 1 then:then];
}

- (ODataExpression)lower:(ORMPlanCondition)condition
{
    var kind = [condition kind];

    switch (kind)
    {
        case ORMPlanAnd:
        case ORMPlanOr:
            var parts = [],
                operands = [condition operands] || [];

            for (var i = 0; i < operands.length; i++)
            {
                /* Asks nothing beside what the others ask. */
                if ([operands[i] kind] === ORMPlanMaybe && kind === ORMPlanAnd)
                    continue;

                var part = [self lower:operands[i]];

                if (part == nil)
                    return nil;

                parts.push(part);
            }

            if (parts.length === 0)
                return [ODataExpression literalWithValue:YES];

            return [self all:parts connective:kind === ORMPlanAnd ? @"and" : @"or"];

        case ORMPlanNot:
            return [self not:[self lower:[condition operand]]];

        case ORMPlanCompare:
            if ([[condition left] usesBag] || [[condition right] usesBag] || [[condition left] isBeyondFilter] || [[condition right] isBeyondFilter])
            {
                /* Checked on the answers where it is a condition of its own;
                   inside another, said by nothing. */
                [self note:[condition description] + @" is not asked of the service."];

                return [ODataExpression literalWithValue:YES];
            }

            return [self binary:[ORMODataOperators objectForKey:[condition comparison]] left:[self value:[condition left]]
                          right:[self value:[condition right]]];

        case ORMPlanNotNull:
            return [self binary:@"ne" left:[self expressionFor:[condition path] entity:nil] right:[ODataExpression literalWithValue:[CPNull null]]];

        case ORMPlanExists:
            return [self any:[condition path] variable:[condition variable] where:[condition operand]];

        case ORMPlanCount:
            return [self count:condition];

        case ORMPlanAggregate:
            return [self aggregate:condition];

        case ORMPlanIsOf:
            return [self isOf:condition];

        case ORMPlanSame:
            var entity = nil,
                left = [self expressionFor:[condition path] entity:@ref(entity)],
                right = [self expressionFor:[condition otherPath] entity:nil];

            return left != nil && right != nil ? [self object:left is:right entity:entity] : nil;

        case ORMPlanAmong:
            return [self among:[condition path] trail:[condition trail]];

        case ORMPlanMatches:
            return [self matches:condition];

        /* Asks nothing of the objects read. */
        case ORMPlanMaybe:
            return [ODataExpression literalWithValue:YES];
    }

    return nil;
}

/* Whether the path's object is of the entity: isof(). */
- (ODataExpression)isOf:(ORMPlanCondition)condition
{
    var target = [self entityNamed:[condition entityName]],
        type = target != nil ? [_mapper qualifiedTypeForEntity:target] : nil,
        error = nil,
        name = type != nil ? [ODataExpression cast:type of:nil error:@ref(error)] : nil,
        read = [[condition path] variable] == nil && !([[[condition path] steps] count] > 0) && _depth === 0,
        object = read ? nil : [self expressionFor:[condition path] entity:nil];

    if (name == nil || (!read && object == nil))
    {
        [self fail:error];

        return nil;
    }

    var made = [ODataExpression call:@"isof" arguments:read ? [name] : [object, name] error:@ref(error)];

    if (made == nil)
        [self fail:error];

    return made;
}

/* A count: of all the members, the collection's; of those meeting a
   condition, some or none as a lambda, else $count($filter=...) with the
   member written $this. */
- (ODataExpression)count:(ORMPlanCondition)condition
{
    var op = [ORMODataOperators objectForKey:[condition comparison]],
        n = [condition number],
        member = nil,
        of = [self expressionFor:[condition path] entity:@ref(member)];

    if (of == nil)
        return nil;

    var number = [ODataExpression literalWithValue:n];

    if ([condition operand] == nil)
        return [self binary:op left:[ODataExpression countOf:of] right:number];

    var some = (op === @"gt" && n === 0) || (op === @"ge" && n === 1) || (op === @"ne" && n === 0),
        none = (op === @"eq" && n === 0) || (op === @"lt" && n === 1) || (op === @"le" && n === 0);

    if (some || none)
    {
        var any = [self any:[condition path] variable:[condition variable] where:[condition operand]];

        return some ? any : [self not:any];
    }

    [_bound setObject:member forKey:[condition variable]];
    [_written setObject:@"$this" forKey:[condition variable]];
    _depth++;

    var filter = [self lower:[condition operand]];

    _depth--;
    [_written removeObjectForKey:[condition variable]];
    [_bound removeObjectForKey:[condition variable]];

    return filter != nil ? [self binary:op left:[ODataExpression countOf:of filter:filter] right:number] : nil;
}

- (ODataExpression)aggregate:(ORMPlanCondition)condition
{
    var member = nil,
        of = [self expressionFor:[condition path] entity:@ref(member)];

    if (of == nil)
        return nil;

    if ([condition operand] != nil)
        [self note:[condition function] + @" of " + [[condition valuePath] description] + @" is over every member of "
            + [[condition path] description] + @", not only those meeting the conditions below it: OData aggregates no filtered collection."];

    var wire = [self wirePathFor:[[condition valuePath] keys] from:member entity:nil];

    if (wire == nil)
        return nil;

    var error = nil,
        aggregate = [ODataAggregate aggregateOfPath:wire method:[condition function] alias:@"value" error:@ref(error)],
        made = aggregate != nil ? [ODataExpression aggregateOf:of aggregate:aggregate error:@ref(error)] : nil;

    if (made == nil)
    {
        [self fail:error];

        return nil;
    }

    return [self binary:[ORMODataOperators objectForKey:[condition comparison]] left:made right:[self literal:[condition constant]]];
}

/* A join: the plan as a request of its own, made first, and in its place
   an alias -filterJoining: puts the rows it answers in. */
- (ODataExpression)matches:(ORMPlanCondition)condition
{
    var free = [[[condition plan] condition] freeVariables] || [];

    if ([condition variable] != nil || [free count] > 0)
    {
        /* Correlated: the joined objects depend on each object this one
           reads, which a request made first cannot know. */
        [self note:@"The join with " + [[condition plan] entityName] + @" depends on each " + [_read name]
            + @" read, which takes a request for each: not made, and the join left out."];

        return [ODataExpression literalWithValue:YES];
    }

    var error = nil,
        joined = [ORMQueryOData requestForPlan:[condition plan] model:_managed error:@ref(error)];

    if (joined == nil)
    {
        [self fail:error];

        return nil;
    }

    if (![self takes:joined])
        return nil;

    var joinedNotes = [joined notes];

    for (var i = 0; i < joinedNotes.length; i++)
        [self note:joinedNotes[i]];

    var theirEntity = [self entityNamed:[[condition plan] entityName]],
        pairs = [],
        ours = [],
        select = [],
        expand = [],
        conditionPairs = [condition pairs] || [];

    for (var i = 0; i < conditionPairs.length; i++)
    {
        var ourEntity = nil,
            our = [self expressionFor:conditionPairs[i][0] entity:@ref(ourEntity)],
            reached = nil,
            theirs = [self wirePathFor:[conditionPairs[i][1] keys] from:theirEntity entity:@ref(reached)];

        if (our == nil || theirs == nil)
            return nil;

        if (reached == nil)
        {
            ours.push(our);
            pairs.push([[our memberPath] || [[our description]], theirs]);

            var item = [ODataSelectItem itemWithPath:theirs error:@ref(error)];

            if (item == nil)
            {
                [self fail:error];

                return nil;
            }

            select.push(item);
            continue;
        }

        /* A part that is an entity: compared by its key. */
        var keyOptions = [[ODataMutableQueryOptions alloc] init],
            keySelect = [],
            key = [self keyOf:reached];

        for (var k = 0; k < key.length; k++)
        {
            var ourKey = [ODataExpression member:key[k] of:our error:@ref(error)],
                keyItem = ourKey != nil ? [ODataSelectItem itemWithPath:[key[k]] error:@ref(error)] : nil;

            if (keyItem == nil)
            {
                [self fail:error];

                return nil;
            }

            ours.push(ourKey);
            pairs.push([[ourKey memberPath] || [[ourKey description]], theirs.concat([key[k]])]);
            keySelect.push(keyItem);
        }

        [keyOptions setSelect:keySelect];

        var expandItem = [ODataExpandItem itemWithPath:theirs options:keyOptions error:@ref(error)];

        if (expandItem == nil)
        {
            [self fail:error];

            return nil;
        }

        expand.push(expandItem);
    }

    var options = [[ODataMutableQueryOptions alloc] init];

    [options setFilter:[joined filter]];
    [options setSelect:select];
    [options setExpand:expand];

    var join = [[ORMQueryODataJoin alloc] init];

    [join setName:[[condition definition] name] || @"join" + (_joins.length + 1)];
    [join setEntityName:[[condition plan] entityName]];
    [join setCollectionPath:[joined collectionPath]];
    [join setOptions:options];
    [join setPairs:pairs];
    [join setOurs:ours];
    [join setMapper:_mapper];
    _joins.push(join);

    var alias = [ODataExpression alias:[join name] error:@ref(error)];

    if (alias == nil)
        [self fail:error];

    return alias;
}

#pragma mark Joins page by page

/* A join among the plan's conditions as a request for each page: its plan
   without what it says of the object read, which must be its parts'
   equality with the joined objects' (more pairs); NO for another. */
- (BOOL)pageJoin:(ORMPlanCondition)condition
{
    var outer = [condition variable],
        ours = [],
        theirs = [],
        conditionPairs = [condition pairs] || [];

    for (var i = 0; i < conditionPairs.length; i++)
    {
        if ([conditionPairs[i][0] variable] != nil || [conditionPairs[i][1] variable] != nil)
            return NO;

        ours.push([conditionPairs[i][0] keys]);
        theirs.push([conditionPairs[i][1] keys]);
    }

    var joinedCondition = [[condition plan] condition],
        conjuncts = ORMODataConjuncts(joinedCondition),
        rest = [],
        checks = [];

    for (var i = 0; i < conjuncts.length; i++)
    {
        var conjunct = conjuncts[i],
            free = [conjunct freeVariables] || [];

        if (!([free count] > 0))
        {
            rest.push(conjunct);
            continue;
        }

        if (outer == nil || [free count] !== 1 || ![free containsObject:outer])
            return NO;

        var equality = [conjunct kind] === ORMPlanSame
            || ([conjunct kind] === ORMPlanCompare && [conjunct comparison] === @"=" && [[conjunct left] path] != nil && [[conjunct right] path] != nil);

        /* Checked on the answers, the object of the page bound. */
        if (!equality)
        {
            checks.push(conjunct);
            continue;
        }

        var a = [conjunct kind] === ORMPlanSame ? [conjunct path] : [[conjunct left] path],
            b = [conjunct kind] === ORMPlanSame ? [conjunct otherPath] : [[conjunct right] path],
            outside = [a variable] === outer ? a : b,
            inside = outside === a ? b : a;

        if ([inside variable] != nil || [outside variable] !== outer)
            return NO;

        ours.push([outside keys]);
        theirs.push([inside keys]);
    }

    var error = nil,
        joined = [ORMQueryOData requestForPlan:[ORMQueryPlan planReading:[[condition plan] entityName] where:ORMODataAllOf(rest)
                                                                 columns:[] sorts:[] notes:[]]
                                         model:_managed error:@ref(error)];

    if (joined == nil)
    {
        [self fail:error];

        return NO;
    }

    if (![self takes:joined])
        return NO;

    var joinedNotes = [joined notes];

    for (var i = 0; i < joinedNotes.length; i++)
        [self note:joinedNotes[i]];

    /* The parts as wire paths, an entity's by its key. */
    var theirEntity = [self entityNamed:[[condition plan] entityName]],
        ourKeys = [],
        pairs = [];

    for (var i = 0; i < ours.length; i++)
    {
        var ourEnd = nil,
            theirEnd = nil,
            ourWire = [self wirePathFor:ours[i] from:_read entity:@ref(ourEnd)],
            theirWire = [self wirePathFor:theirs[i] from:theirEntity entity:@ref(theirEnd)];

        if (ourWire == nil || theirWire == nil)
            return NO;

        if (ourEnd == nil)
        {
            ourKeys.push(ours[i]);
            pairs.push([ourWire, theirWire]);
            continue;
        }

        var key = [self keyAttributesOf:ourEnd];

        for (var k = 0; k < key.length; k++)
        {
            var wire = [_mapper propertyForAttribute:key[k]];

            ourKeys.push(ours[i].concat([[key[k] name]]));
            pairs.push([ourWire.concat([wire]), theirWire.concat([wire])]);
        }
    }

    var join = [[ORMQueryODataJoin alloc] init];

    [join setName:@"page" + (_pageJoins.length + 1)];
    [join setEntityName:[[condition plan] entityName]];
    [join setCollectionPath:[joined collectionPath]];
    [join setOptions:[joined options]];
    [join setJoinedFilter:[joined filter]];
    [join setPairs:pairs];
    [join setOurKeys:ourKeys];
    [join setMapper:_mapper];
    [join setEntity:theirEntity];

    if (checks.length > 0)
    {
        var check = ORMODataAllOf(checks),
            paths = [[ORMODataRows alloc] initWithPlan:nil read:theirEntity mapper:_mapper],
            /* The joined objects with what the pairs and the check read of
               them. */
            level = [ORMODataLevel levelOf:theirEntity],
            read = [paths pathsOf:check from:nil].slice();

        for (var i = 0; i < conditionPairs.length; i++)
            read.push([conditionPairs[i][1] keys]);

        [self need:read from:theirEntity into:level];

        var rowOptions = [[ODataMutableQueryOptions alloc] init];

        if (![self level:level into:rowOptions])
            return NO;

        [join setCheck:check];
        [join setOuter:outer];
        [join setRowOptions:rowOptions];
        [join setOuterKeys:[paths pathsOf:check from:outer]];
    }

    _pageJoins.push(join);

    return YES;
}

#pragma mark The request

/* Whether the condition is one the filter cannot say, but the answers can
   be checked by: an aggregate of a bag, or of the members meeting
   conditions (which ODataKit's service does not compute). */
- (BOOL)checked:(ORMPlanCondition)condition
{
    if (condition == nil)
        return NO;

    var kind = [condition kind];

    if (kind === ORMPlanCompare)
        return [[condition left] usesBag] || [[condition right] usesBag] || [[condition left] isBeyondFilter] || [[condition right] isBeyondFilter];

    if (kind === ORMPlanAggregate && [condition operand] != nil)
        return YES;

    if (kind === ORMPlanMatches)
        return [self correlated:condition];

    var operands = [condition operands] || [];

    for (var i = 0; i < operands.length; i++)
        if ([self checked:operands[i]])
            return YES;

    return [self checked:[condition operand]];
}

/* What the filter can say of a condition it cannot say whole: the parts it
   cannot dropped where that only widens what it asks (an and, a some's
   conditions); nil where nothing is left, or under a not or an or. */
- (ORMPlanCondition)weakened:(ORMPlanCondition)condition
{
    if (![self checked:condition])
        return condition;

    if ([condition kind] === ORMPlanAnd)
    {
        var parts = [],
            operands = [condition operands];

        for (var i = 0; i < operands.length; i++)
        {
            var part = [self weakened:operands[i]];

            if (part != nil)
                parts.push(part);
        }

        return ORMODataAllOf(parts);
    }

    if ([condition kind] === ORMPlanExists)
    {
        var body = [self weakened:[condition operand]];

        return [ORMPlanCondition exists:[condition path] variable:body != nil ? [condition variable] : nil where:body];
    }

    return nil;
}

/* Whether the service's answer meets the checks. */
- (BOOL)keeps:(Object)json
{
    for (var i = 0; i < _checks.length; i++)
        if (![_rows holds:_checks[i] object:ORMODataObjectOf(json, _read) bindings:@{}])
            return NO;

    return YES;
}

- (void)lower
{
    if ([_plan entityName] == nil)
        return;

    _read = [self entityNamed:[_plan entityName]];

    if (_read == nil)
        return;

    _entityName = [_plan entityName];
    _collectionPath = [_mapper collectionPathForEntity:_read];
    _rows = [[ORMODataRows alloc] initWithPlan:_plan read:_read mapper:_mapper];
    [self requestBagsOf:[_plan condition]];

    var columns = [_plan columns] || [];

    for (var i = 0; i < columns.length; i++)
        if ([columns[i] value] != nil)
            [self requestBagsOf:[ORMPlanCondition compare:[columns[i] value] comparison:@"=" with:[columns[i] value]]];

    [_rows setAppliedBags:[_bagApplies allKeys]];

    if ([self keyOf:_read].length === 0)
        [self note:[_read name] + @" has no key in OData, so the service does not serve it: map it with ServeOData."];

    /* The joins among the plan's conditions, asked for page by page; the
       rest in the filter. */
    var conjuncts = ORMODataConjuncts([_plan condition]),
        kept = [];

    for (var i = 0; i < conjuncts.length; i++)
    {
        var conjunct = conjuncts[i];

        if ([conjunct kind] === ORMPlanMaybe || ([conjunct kind] === ORMPlanMatches && [conjunct boundVariable] == nil && [self pageJoin:conjunct]))
            continue;

        if ([self checked:conjunct])
        {
            /* What the filter cannot say: checked on the answers, the filter
               asking what it can of it. */
            _checks.push(conjunct);
            [self requestWholeJoinsOf:conjunct];

            var weaker = [self weakened:conjunct];

            if (weaker != nil)
                kept.push(weaker);

            continue;
        }

        if (_error != nil)
            return;

        kept.push(conjunct);
    }

    var rest = ORMODataAllOf(kept);

    _filter = rest != nil ? [self lower:rest] : nil;

    if (_error != nil)
        return;

    var options = [[ODataMutableQueryOptions alloc] init];

    [options setFilter:_filter];

    if (![self selectInto:options] || ![self orderInto:options])
        return;

    _options = options;
}

/* Whether a computed column is of the object read alone, in arithmetic
   $compute says. */
- (BOOL)isOwnComputed:(ORMPlanColumn)column
{
    var value = [column value];

    if (value == nil || [value operands] == nil || [value isBeyondFilter] || [value usesBag])
        return NO;

    var paths = [value paths] || [];

    for (var i = 0; i < paths.length; i++)
    {
        if ([paths[i] variable] != nil)
            return NO;

        var steps = [paths[i] steps] || [];

        for (var s = 0; s < steps.length; s++)
            if ([steps[s] key] == nil)
                return NO;
    }

    return YES;
}

/* $select and $expand: each column's identifier, or its value, at the
   level its path expands to; the key wherever nothing else is. */
- (BOOL)selectInto:(ODataMutableQueryOptions)options
{
    var joinedVariables = [CPMutableSet set],
        top = [ORMODataLevel levelOf:_read],
        computed = [],
        /* What each variable a column may use stands for, from the object
           read. */
        variables = @{},
        computeItems = [],
        aliases = @{},
        columns = [_plan columns] || [];

    [[_plan condition] addJoinedVariablesInside:NO to:joinedVariables];
    [[_plan condition] addVariableKeysTo:variables];

    for (var c = 0; c < columns.length; c++)
    {
        var column = columns[c],
            /* Computed of the object read alone: by the service, its value
               in the answer. */
            byService = [self isOwnComputed:column] ? [self value:[column value]] : nil,
            alias = @"Computed" + (_columnWire.length + 1),
            item = byService != nil ? [ODataComputeItem itemWithExpression:byService alias:alias error:nil] : nil;

        if (item != nil)
        {
            computeItems.push(item);
            [top select].push(alias);
            [aliases setObject:alias forKey:String(_columnWire.length)];
            _columnWire.push([alias]);
            continue;
        }

        if ([column value] != nil)
        {
            /* Computed: what it is computed from, its group, read. */
            [_rows collect:[ORMPlanCondition compare:[column value] comparison:@"=" with:[column value]] bound:variables into:computed top:NO];
            _columnWire.push([]);
            continue;
        }

        if ([[column path] variable] != nil && [joinedVariables containsObject:[[column path] variable]])
        {
            /* A joined entity's (ORMKit's docs/JOINED-ENTITIES.md): its join
               reads it. */
            _columnWire.push([]);
            continue;
        }

        var level = top,
            at = _read,
            keys = [column trail] || [];

        for (var i = 0; i < keys.length; i++)
        {
            var derived = NO,
                property = [at orm_propertyNamed:keys[i] ofSubentity:@ref(derived)];

            if (property == nil)
            {
                [self fail:ORMODataError([at name] + @" has no property " + keys[i] + @".")];

                return NO;
            }

            /* A subentity's: its objects come whole, their own properties
               with them. */
            if (derived)
                [level setAll:YES];

            if ([property isKindOfClass:[CPRelationshipDescription class]])
            {
                at = [property destinationEntity];
                level = [level expanding:[self wireOf:property] entity:at relationship:property];
            }
            else if (i + 1 === keys.length)
            {
                [level select].push([self wireOf:property]);
                at = nil;
            }
        }

        var wire = ([self wirePathFor:keys from:_read entity:nil] || []).slice();

        if (at != nil)
        {
            var identifier = [column identifierKey] != nil ? [[at propertiesByName] objectForKey:[column identifierKey]] : nil;

            if (identifier != nil)
            {
                [level select].push([self wireOf:identifier]);
                wire.push([self wireOf:identifier]);
            }
            else
                [level setAll:YES];
        }

        _columnWire.push(wire);
    }

    /* What the page joins compare and check, and what the rows look at: an
       object's identifying parts too. */
    var read = [_rows neededPaths].slice();

    for (var c = 0; c < columns.length; c++)
    {
        var parts = [columns[c] identifierParts] || [];

        for (var p = 0; p < parts.length; p++)
            read.push(([columns[c] trail] || []).concat(parts[p]));
    }

    [read addObjectsFromArray:computed];

    for (var i = 0; i < _checks.length; i++)
        [read addObjectsFromArray:[_rows pathsOf:_checks[i] from:nil]];

    for (var i = 0; i < _pageJoins.length; i++)
    {
        [read addObjectsFromArray:[_pageJoins[i] ourKeys]];
        [read addObjectsFromArray:[_pageJoins[i] outerKeys] || []];
    }

    [self need:read from:_read into:top];

    if (![self graftUnder:top wire:[]])
        return NO;

    [options setCompute:computeItems];
    [_rows setComputedAliases:aliases];

    return [self level:top into:options];
}

/* The collections read for each page's owners. */
- (CPArray)grafts
{
    return _grafts;
}

/* The collections under a to-one, each a graft rather than expanded with
   every object read; the object read's own collections stay expanded (each
   object's its own). One whose owner has no one key, or whose members no
   to-one back, stays expanded too. */
- (BOOL)graftUnder:(ORMODataLevel)level wire:(CPArray)wire
{
    var names = [level expandNames].slice();

    for (var i = 0; i < names.length; i++)
    {
        var name = names[i],
            child = [[level expand] objectForKey:name],
            relationship = [child relationship];

        if (![relationship isToMany])
        {
            if (![self graftUnder:child wire:wire.concat([name])])
                return NO;

            continue;
        }

        var inverse = [relationship inverseRelationship],
            key = [self keyOf:[level entity]],
            collection = [_mapper collectionPathForEntity:[child entity]];

        if (wire.length === 0 || inverse == nil || [inverse isToMany] || key.length !== 1 || collection == nil)
            continue;

        [child expanding:[self wireOf:inverse] entity:[level entity] relationship:inverse];

        var options = [[ODataMutableQueryOptions alloc] init];

        if (![self level:child into:options])
            return NO;

        var graft = [[ORMODataGraft alloc] init];

        [graft setOwnerWire:wire];
        [graft setOwnerKey:key[0]];
        [graft setName:name];
        [graft setCollectionPath:collection];
        [graft setInverse:[self wireOf:inverse]];
        [graft setMember:[child entity]];
        [graft setOptions:options];
        _grafts.push(graft);
        [[level expandNames] removeObject:name];
        [[level expand] removeObjectForKey:name];
    }

    return YES;
}

/* Each key path selected, or expanded, at its level. */
- (void)need:(CPArray)paths from:(CPEntityDescription)entity into:(ORMODataLevel)top
{
    for (var p = 0; p < paths.length; p++)
    {
        var keys = paths[p],
            level = top,
            at = entity;

        for (var i = 0; i < keys.length; i++)
        {
            var derived = NO,
                property = [at orm_propertyNamed:keys[i] ofSubentity:@ref(derived)];

            if (derived)
                [level setAll:YES];

            if ([property isKindOfClass:[CPRelationshipDescription class]])
            {
                at = [property destinationEntity];
                level = [level expanding:[self wireOf:property] entity:at relationship:property];
            }
            else if (property != nil && ![[level select] containsObject:[self wireOf:property]])
                [level select].push([self wireOf:property]);
        }
    }
}

- (BOOL)level:(ORMODataLevel)level into:(ODataMutableQueryOptions)options
{
    var error = nil;

    if (![level all])
    {
        var names = [self keyOf:[level entity]].slice(),
            selected = [level select];

        for (var i = 0; i < selected.length; i++)
            if (names.indexOf(selected[i]) === -1)
                names.push(selected[i]);

        var select = [];

        for (var i = 0; i < names.length; i++)
        {
            var item = [ODataSelectItem itemWithPath:[names[i]] error:@ref(error)];

            if (item == nil)
            {
                [self fail:error];

                return NO;
            }

            select.push(item);
        }

        [options setSelect:select];
    }

    var expand = [],
        expandNames = [level expandNames];

    for (var i = 0; i < expandNames.length; i++)
    {
        var inner = [[ODataMutableQueryOptions alloc] init];

        if (![self level:[[level expand] objectForKey:expandNames[i]] into:inner])
            return NO;

        var expandItem = [ODataExpandItem itemWithPath:[expandNames[i]] options:inner error:@ref(error)];

        if (expandItem == nil)
        {
            [self fail:error];

            return NO;
        }

        expand.push(expandItem);
    }

    [options setExpand:expand];

    return YES;
}

/* The key, as the last of an $orderby read by offset: objects the sorts
   tie on then come in one order, page after page. */
- (CPArray)keyOrderAfter:(CPArray)items
{
    var order = (items || []).slice(),
        keyNames = [self keyNames],
        sorts = [_plan sorts] || [];

    for (var k = 0; k < keyNames.length; k++)
    {
        var sorted = NO;

        for (var s = 0; s < sorts.length; s++)
            sorted = sorted || ([[[sorts[s] path] keys] count] === 1 && [[sorts[s] path] keys][0] === keyNames[k]);

        var wire = sorted ? nil : [self wirePathFor:[keyNames[k]] from:_read entity:nil],
            path = wire != nil ? [ODataExpression memberPath:wire of:nil error:nil] : nil;

        if (path != nil)
            order.push([ODataOrderItem itemWithExpression:path descending:NO]);
    }

    return order;
}

- (BOOL)orderInto:(ODataMutableQueryOptions)options
{
    var items = [],
        sorts = [_plan sorts] || [];

    for (var i = 0; i < sorts.length; i++)
    {
        var wire = [self wirePathFor:[[sorts[i] path] keys] from:_read entity:nil],
            error = nil,
            path = wire != nil ? [ODataExpression memberPath:wire of:nil error:@ref(error)] : nil,
            item = path != nil ? [ODataOrderItem itemWithExpression:path descending:![sorts[i] ascending]] : nil;

        if (item == nil)
        {
            [self fail:error];

            return NO;
        }

        items.push(item);
    }

    [options setOrderBy:items];

    return YES;
}

/* The query items of options, name=value each, joined by &. */
var ORMODataQuery = function(options)
{
    var items = [options queryItemsWithError:nil] || [],
        texts = [];

    for (var i = 0; i < items.length; i++)
        texts.push(items[i].join("="));

    return texts.join("&");
};

/* "$filter=...&$select=...", not percent-encoded: to read. */
- (CPString)queryText
{
    if (_variants != nil)
        return [_variants valueForKey:@"queryText"].join("\n");

    return _options != nil ? ORMODataQuery(_options) : @"";
}

var ORMRequestLine = function(path, options)
{
    var query = options != nil ? ORMODataQuery(options) : @"";

    return @"GET " + path + (query.length > 0 ? @"?" : @"") + query + "\n";
};

/* The requests to read: "GET Employees?$filter=...", each join's first. */
- (CPString)requestText
{
    if (_variants != nil)
    {
        var text = @"";

        for (var i = 0; i < _variants.length; i++)
            text += @"alternative " + (i + 1) + @":\n" + [_variants[i] requestText];

        return text + ([[_plan rowSortColumns] count] > 0 ? @"their rows merged in the order, none twice\n" : @"their rows one after another, none twice\n");
    }

    if (_collectionPath == nil)
        return @"";

    var text = @"",
        applied = ([_bagApplies allKeys] || []).slice().sort();

    for (var i = 0; i < applied.length; i++)
    {
        var name = applied[i],
            apply = [self applyOfBag:name scope:nil error:nil];

        text += name + @", aggregated by the service" + ([self scopeOfBag:name] != nil ? @" for each page's groups" : @"") + @":\nGET "
            + [[_bagApplies objectForKey:name] objectForKey:@"collection"] + @"?$apply="
            + (apply != nil ? [ODataApplyTransformation stringForTransformations:apply] : @"?") + "\n";
    }

    var bagNames = ([_bags allKeys] || []).slice().sort();

    for (var i = 0; i < bagNames.length; i++)
    {
        var name = bagNames[i];

        if (![_bagRows containsObject:name])
            continue;

        var bag = [[_bags objectForKey:name] requestText],
            scope = [_bagScopes objectForKey:name];

        if (scope != nil)
            text += name + @", for each page, where " + scope[1].join("/") + @" is one of the page's " + [scope[0] description] + @":\n" + bag;
        else
            text += name + @", read whole:\n" + bag;
    }

    for (var i = 0; i < _wholeJoins.length; i++)
    {
        var join = _wholeJoins[i];

        if ([join pageScope] != nil)
        {
            var parts = [],
                scope = [join pageScope];

            for (var p = 0; p < scope.length; p++)
                parts.push(scope[p][2].join("/"));

            text += [join name] + @", for each page, where " + parts.join(", ") + @" are one of the page's: "
                + ORMRequestLine([join collectionPath], [join options]);
        }
        else
            text += [join name] + @", read whole: " + ORMRequestLine([join collectionPath], [join options]);
    }

    for (var i = 0; i < _joins.length; i++)
        text += [_joins[i] name] + @": " + ORMRequestLine([_joins[i] collectionPath], [_joins[i] options]);

    if (_joins.length > 0)
        text += @"then, each @join its rows' parts:\n";

    for (var i = 0; i < _grafts.length; i++)
        text += [_grafts[i] name] + @" of each page's " + [_grafts[i] ownerWire].join("/") + @", once each: "
            + ORMRequestLine([_grafts[i] collectionPath], [_grafts[i] options]);

    text += ORMRequestLine(_collectionPath, _options);

    var seek = [self seek];

    text += seek != nil ? @"  in pages ordered by " + [seek orderText] + @", each after the last one's\n" : @"  in pages by $skip\n";

    for (var i = 0; i < _pageJoins.length; i++)
    {
        var pairs = [],
            joinPairs = [_pageJoins[i] pairs];

        for (var p = 0; p < joinPairs.length; p++)
            pairs.push(joinPairs[p][0].join("/") + @" = " + joinPairs[p][1].join("/"));

        text += @"and for each page, " + [_pageJoins[i] name] + @": " + ORMRequestLine([_pageJoins[i] collectionPath], [_pageJoins[i] options])
            + @"  grouped by " + pairs.join(", ") + @", of the page's values\n";
    }

    return text;
}

- (CPURL)URLWithServiceRoot:(CPURL)serviceRoot error:(@ref)error
{
    if (_collectionPath == nil)
        return nil;

    var builder = [[ODataQueryBuilder alloc] initWithMapper:_mapper serviceRoot:serviceRoot];

    return [builder URLForPath:_collectionPath options:_options error:error];
}

/* The filter with each join's rows, by its name, as the service answered
   them (JSON objects), in its place: its parts equal to one row's. */
- (ODataExpression)filterJoining:(CPDictionary)joined error:(@ref)error
{
    var values = @{};

    for (var j = 0; j < _joins.length; j++)
    {
        var join = _joins[j],
            alternatives = [],
            rows = [joined objectForKey:[join name]] || [],
            pairs = [join pairs];

        for (var r = 0; r < rows.length; r++)
        {
            var parts = nil;

            for (var i = 0; i < pairs.length; i++)
            {
                var value = rows[r],
                    names = pairs[i][1];

                for (var n = 0; n < names.length; n++)
                    value = ORMJSONIsObject(value) ? ORMJSONOf(value, names[n]) : nil;

                var equal = [ODataExpression binary:@"eq" left:[join ours][i] right:ORMLiteralAt(value, names, [join entity], _mapper) error:error];

                parts = ORMODataJoined(parts, @"and", equal, error);

                if (parts == nil)
                    return nil;
            }

            alternatives.push(parts);
        }

        var any = nil;

        for (var a = 0; a < alternatives.length; a++)
        {
            any = ORMODataJoined(any, @"or", alternatives[a], error);

            if (any == nil)
                return nil;
        }

        [values setObject:any || [ODataExpression literalWithValue:NO] forKey:@"@" + [join name]];
    }

    return [_filter expressionReplacing:values];
}

- (CPArray)rowsOf:(Object)json
{
    return [_rows rowsOf:json];
}

- (CPEntityDescription)readEntity
{
    return _read;
}

/* Each column's wire path, its identifier's at the end. */
- (CPArray)columnWire
{
    return (_columnWire || []).slice();
}

- (ODataPropertyMapper)mapper
{
    return _mapper;
}

/* The plan read from the service at the root, through the transport. */
- (ORMQueryODataCursor)cursorWithTransport:(id)transport serviceRoot:(CPURL)serviceRoot
{
    if (_variants != nil)
    {
        var cursors = [];

        for (var i = 0; i < _variants.length; i++)
        {
            var each = [_variants[i] cursorWithTransport:transport serviceRoot:serviceRoot];

            if (each == nil)
                return nil;

            cursors.push(each);
        }

        var reader = [[ORMUnionReader alloc] initWithVariants:cursors columnTitles:[[_plan columns] valueForKey:@"title"]
                                                  sortColumns:[_plan rowSortColumns] outerColumns:[_plan outerColumns]];

        return [[ORMQueryODataCursor alloc] initWithUnion:reader];
    }

    /* A run of its own: windows made of what the service had before are not
       this one's. */
    [_rows forgetWindows];

    return _collectionPath != nil ? [[ORMQueryODataCursor alloc] initWithRequest:self transport:transport serviceRoot:serviceRoot] : nil;
}

/* The request with the joins' rows, at the service's root. */
- (CPURL)URLJoining:(CPDictionary)joined serviceRoot:(CPURL)serviceRoot error:(@ref)error
{
    var filter = [self filterJoining:joined error:error];

    if (filter == nil && _filter != nil)
        return nil;

    var options = [_options mutableCopy];

    [options setFilter:filter];

    var builder = [[ODataQueryBuilder alloc] initWithMapper:_mapper serviceRoot:serviceRoot];

    return [builder URLForPath:_collectionPath options:options error:error];
}

@end

#pragma mark The cursor

/* The values at a wire path of an entity as JSON: each one, through arrays
   (an expanded to-many). */
var ORMJSONValues = function(json, path)
{
    var values = [json == nil ? [CPNull null] : json];

    for (var p = 0; p < path.length; p++)
    {
        var next = [];

        for (var i = 0; i < values.length; i++)
        {
            var member = ORMJSONIsObject(values[i]) ? ORMJSONOf(values[i], path[p]) : nil;

            if (Array.isArray(member))
                next = next.concat(member);
            else
                next.push(member == nil ? [CPNull null] : member);
        }

        values = next;
    }

    return values.length > 0 ? values : [[CPNull null]];
};

/* The first value at a wire path: CPNull for none. */
var ORMJSONFirst = function(json, path)
{
    return ORMJSONValues(json, path)[0];
};

/* The owner an object read reaches by the wire path: its JSON; nil for
   none. */
var ORMGraftOwner = function(json, wire)
{
    for (var i = 0; i < wire.length; i++)
        json = ORMJSONIsObject(json) ? ORMJSONOf(json, wire[i]) : nil;

    return ORMJSONIsObject(json) ? json : nil;
};

/* Expressions joined by the connective, the first error stopping it: nil
   then. */
var ORMODataAny = function(parts, connective, error)
{
    var any = nil;

    for (var i = 0; i < parts.length; i++)
    {
        any = ORMODataJoined(any, connective, parts[i], error);

        if (any == nil)
            return nil;
    }

    return any;
};

/* Each of the tuples (arrays of values at the wires) as an equality with
   their wire paths, joined by or: [the expression, or nil and the error]. */
var ORMODataTuplesFilter = function(tuples, wires, entity, mapper, error)
{
    var alternatives = [];

    for (var t = 0; t < tuples.length; t++)
    {
        var all = [];

        for (var i = 0; i < wires.length; i++)
        {
            var path = [ODataExpression memberPath:wires[i] of:nil error:error],
                equal = path != nil ? [ODataExpression binary:@"eq" left:path right:ORMLiteralAt(tuples[t][i], wires[i], entity, mapper) error:error]
                                    : nil;

            if (equal == nil)
                return nil;

            all.push(equal);
        }

        var conjunction = ORMODataAny(all, @"and", error);

        if (conjunction == nil)
            return nil;

        alternatives.push(conjunction);
    }

    return ORMODataAny(alternatives, @"or", error);
};

/* The plan read from the service, a page at a time, as the interpreter
   reads it (docs/CURSORS.md): ORMPageReader over a tree of cursors whose
   leaf reads the request's objects. Each read is an exchange through the
   transport; a completion is called once, when what it waits on is in. */
@implementation ORMQueryODataCursor : CPObject
{
    ORMQueryOData       _request;
    id                  _transport;
    CPURL               _root;
    ODataPropertyMapper _mapper;
    /* The request's options, its joins' rows put in, once fetched. */
    ODataQueryOptions   _options;
    /* Pages of what the cursors read (docs/CURSORS.md). */
    ORMPageReader       _reader;
    /* Each graft's members read in this run, by the graft's place among the
       request's, then by its owner's key (ORMTupleKeyOf). */
    Object              _grafted;
    /* A union's, reading its variants' cursors. */
    ORMUnionReader      _union;
    /* Anded to the request's filter: a bag read for a page's groups. */
    ODataExpression     _extraFilter    @accessors(property=extraFilter);
}

- (id)initWithUnion:(ORMUnionReader)reader
{
    if (self = [super init])
        _union = reader;

    return self;
}

- (id)initWithRequest:(ORMQueryOData)request transport:(id)transport serviceRoot:(CPURL)root
{
    if (self = [super init])
    {
        _request = request;
        _transport = transport;
        _root = root;
        _mapper = [request mapper];
    }

    return self;
}

- (BOOL)atEnd
{
    if (_union != nil)
        return [_union atEnd];

    return _reader != nil && [_reader atEnd];
}

/* A GET of the URL: completion(its value, its next link, error). */
- (void)get:(CPURL)url completion:(Function)completion
{
    var exchange = [[ODataExchange alloc] initWithRequest:[CPURLRequest requestWithURL:url] target:self action:@selector(got:)];

    [exchange setContext:{ url: url, completion: completion }];
    [_transport startExchange:exchange];
}

- (void)got:(ODataExchange)exchange
{
    var context = [exchange context],
        response = [exchange URLResponse],
        status = [response isKindOfClass:[CPHTTPURLResponse class]] ? [response statusCode] : 0,
        data = [exchange data],
        json = nil;

    if (data != nil)
    {
        try
        {
            json = typeof data === "string" ? JSON.parse(data) : data;
        }
        catch (e)
        {
            json = nil;
        }
    }

    if ([exchange error] != nil || status !== 200 || !ORMJSONIsObject(json))
    {
        var error = [exchange error] || [CPError errorWithDomain:ORMQueryPlanErrorDomain code:4
            userInfo:@{ CPLocalizedDescriptionKey: [context.url absoluteString] + @" answered " + status + @": " + (typeof data === "string" ? data : @"") }];

        return context.completion(nil, nil, error);
    }

    var next = ORMJSONOf(json, @"@odata.nextLink"),
        value = ORMJSONOf(json, @"value");

    context.completion(Array.isArray(value) ? value : [], ORMPlanIsString(next) ? [CPURL URLWithString:next] : nil, nil);
}

- (CPURL)URLFor:(CPString)path options:(ODataQueryOptions)options error:(@ref)error
{
    var builder = [[ODataQueryBuilder alloc] initWithMapper:_mapper serviceRoot:_root];

    return [builder URLForPath:path options:options error:error];
}

/* Every row of a URL, its next links followed: completion(error). */
- (void)all:(CPURL)url into:(CPArray)rows completion:(Function)completion
{
    [self get:url completion:function(values, next, error)
    {
        [self took:values next:next error:error into:rows completion:completion];
    }];
}

- (void)took:(CPArray)values next:(CPURL)next error:(CPError)error into:(CPArray)rows completion:(Function)completion
{
    if (error != nil)
        return completion(error);

    [rows addObjectsFromArray:values];

    if (next != nil)
        [self all:next into:rows completion:completion];
    else
        completion(nil);
}

/* The request's joins made first, once, their rows put in its filter:
   completion(error). */
- (void)prepare:(Function)completion
{
    if (_options != nil)
        return completion(nil);

    [self prepareJoin:0 joined:@{} completion:completion];
}

- (void)prepareJoin:(int)index joined:(CPDictionary)joined completion:(Function)completion
{
    var joins = [_request joins];

    if (index === joins.length)
        return completion([self prepared:joined]);

    var join = joins[index],
        error = nil,
        url = [join URLWithServiceRoot:_root error:@ref(error)];

    if (url == nil)
        return completion(error);

    var rows = [];

    [self all:url into:rows completion:function(fetched)
    {
        if (fetched != nil)
            return completion(fetched);

        [joined setObject:rows forKey:[join name]];
        [self prepareJoin:index + 1 joined:joined completion:completion];
    }];
}

/* The options with the joins' rows and the extra filter in: nil, or the
   error. */
- (CPError)prepared:(CPDictionary)joined
{
    var error = nil,
        options = [[_request options] mutableCopy];

    if ([[_request joins] count] > 0)
    {
        [options setFilter:[_request filterJoining:joined error:@ref(error)]];

        if ([options filter] == nil)
            return error;
    }

    if (_extraFilter != nil)
    {
        [options setFilter:ORMODataJoined([options filter], @"and", _extraFilter, @ref(error))];

        if ([options filter] == nil)
            return error;
    }

    _options = options;

    return nil;
}

/* A page of the request's objects: in the seek's order, after the last
   page's last object (its values in that order); without them, after the
   offset. completion(values, more, error). */
- (void)scan:(int)count offset:(int)offset after:(CPArray)last completion:(Function)completion
{
    [self prepare:function(unprepared)
    {
        if (unprepared != nil)
            return completion(nil, NO, unprepared);

        [self scanPrepared:count offset:offset after:last completion:completion];
    }];
}

- (void)scanPrepared:(int)count offset:(int)offset after:(CPArray)last completion:(Function)completion
{
    var options = [_options mutableCopy],
        error = nil,
        seek = [_request seek],
        wires = [_request seekWire];

    [options setTop:count];

    if (seek != nil)
    {
        /* In a total order: the sorts, then the key. */
        var order = [],
            parts = [seek order];

        for (var i = 0; i < parts.length; i++)
        {
            var path = [ODataExpression memberPath:wires[i] of:nil error:@ref(error)],
                item = path != nil ? [ODataOrderItem itemWithExpression:path descending:!parts[i][1]] : nil;

            if (item == nil)
                return completion(nil, NO, error);

            order.push(item);
        }

        [options setOrderBy:order];
    }

    var after = seek != nil && last != nil ? [seek after:last] : nil;

    if (after != nil)
    {
        /* After the last one read: (a gt x) or (a eq x and b gt y) ... */
        var operators = { "=": "eq", "!=": "ne", ">": "gt", "<": "lt" },
            alternatives = [],
            order = [seek order];

        for (var a = 0; a < after.length; a++)
        {
            var compared = [];

            for (var p = 0; p < after[a].length; p++)
            {
                var part = after[a][p],
                    index = -1;

                for (var o = 0; o < order.length && index === -1; o++)
                    if (ORMTupleKeyOf(order[o][0]) === ORMTupleKeyOf(part[0]))
                        index = o;

                var path = [ODataExpression memberPath:wires[index] of:nil error:@ref(error)],
                    each = path != nil ? [ODataExpression binary:operators[part[1]] left:path right:[ODataExpression literalWithValue:part[2]] error:@ref(error)]
                                       : nil;

                if (each == nil)
                    return completion(nil, NO, error);

                compared.push(each);
            }

            var conjunction = ORMODataAny(compared, @"and", @ref(error));

            if (conjunction == nil)
                return completion(nil, NO, error);

            alternatives.push(conjunction);
        }

        var any = ORMODataAny(alternatives, @"or", @ref(error));

        [options setFilter:any != nil ? ORMODataJoined([options filter], @"and", any, @ref(error)) : nil];

        if ([options filter] == nil)
            return completion(nil, NO, error);
    }
    else
    {
        [options setSkip:offset];

        if (seek == nil)
            [options setOrderBy:[_request keyOrderAfter:[options orderBy]]];
    }

    var url = [self URLFor:[_request collectionPath] options:options error:@ref(error)];

    if (url == nil)
        return completion(nil, NO, error);

    [self get:url completion:function(values, next, fetched)
    {
        /* A next link: the service pages it too, and what came is not the
           end, however few. */
        completion(values, next != nil, fetched);
    }];
}

/* A correlated join's objects: those with the page's values, or (no page)
   all of them. completion(objects, error). */
- (void)readJoin:(ORMQueryODataJoin)join page:(CPArray)page completion:(Function)completion
{
    var error = nil,
        options = [[join options] mutableCopy];

    if (page != nil)
    {
        var narrowed = [_request join:join filterFor:page error:@ref(error)];

        /* None of the page's values: none of them. */
        if (narrowed == nil)
            return completion(error == nil ? [] : nil, error);

        [options setFilter:ORMODataJoined([options filter], @"and", narrowed, @ref(error))];

        if ([options filter] == nil)
            return completion(nil, error);
    }

    var url = [self URLFor:[join collectionPath] options:options error:@ref(error)];

    if (url == nil)
        return completion(nil, error);

    var found = [];

    [self all:url into:found completion:function(fetched)
    {
        if (fetched != nil)
            return completion(nil, fetched);

        var objects = [];

        for (var i = 0; i < found.length; i++)
            objects.push(ORMODataObjectOf(found[i], [join entity]));

        completion(objects, nil);
    }];
}

/* A bag's rows: those of the page's groups, or (no page) all of them.
   completion(rows, error). */
- (void)readBag:(CPString)name page:(CPArray)page completion:(Function)completion
{
    var applied = [[_request bagApplies] objectForKey:name];

    if (applied != nil)
        return [self readAppliedBag:name applied:applied page:page completion:completion];

    var cursor = [[_request rowRequestOf:name] cursorWithTransport:_transport serviceRoot:_root];

    if (cursor == nil)
        return completion(nil, ORMODataError(name + @" is read from nothing the service serves."));

    if (page != nil)
    {
        var error = nil;

        [cursor setExtraFilter:[_request bag:name filterFor:page error:@ref(error)]];

        /* No group: none of its rows. */
        if ([cursor extraFilter] == nil)
            return completion(error == nil ? [] : nil, error);
    }

    [self readRowsOf:cursor into:[] completion:completion];
}

/* Every page of the cursor's rows. */
- (void)readRowsOf:(ORMQueryODataCursor)cursor into:(CPArray)rows completion:(Function)completion
{
    [cursor nextPage:256 completion:function(read, error)
    {
        if (read == nil)
            return completion(nil, error);

        [rows addObjectsFromArray:[read rows]];

        if (![cursor atEnd])
            return [self readRowsOf:cursor into:rows completion:completion];

        completion(rows, nil);
    }];
}

/* The page's objects with the grafts' members put in: completion(grafted,
   error). */
- (void)graft:(CPArray)values completion:(Function)completion
{
    [self graft:values from:0 completion:completion];
}

/* The grafts from the one at index on: the members of owners not yet read
   in this run read at once, by the owners' keys; then each object read's
   owner given its members. */
- (void)graft:(CPArray)values from:(int)index completion:(Function)completion
{
    var grafts = [_request grafts];

    if (index >= grafts.length || values.length === 0)
        return completion(values, nil);

    var graft = grafts[index];

    if (_grafted == nil)
        _grafted = {};

    if (!_grafted.hasOwnProperty(index))
        _grafted[index] = {};

    var had = _grafted[index],
        wanted = [],
        seen = {};

    for (var i = 0; i < values.length; i++)
    {
        var owner = ORMGraftOwner(values[i], [graft ownerWire]),
            key = owner != nil ? ORMJSONOf(owner, [graft ownerKey]) : nil,
            keyed = ORMTupleKeyOf(key);

        if (key != nil && key !== [CPNull null] && !had.hasOwnProperty(keyed) && !seen.hasOwnProperty(keyed))
        {
            seen[keyed] = YES;
            wanted.push([key]);
        }
    }

    if (wanted.length === 0)
        return [self put:graft into:values members:had then:index completion:completion];

    var error = nil,
        wire = [[graft inverse], [graft ownerKey]],
        any = ORMODataTuplesFilter(wanted, [wire], [graft member], _mapper, @ref(error));

    if (any == nil)
        return completion(nil, error);

    var options = [[graft options] mutableCopy];

    [options setFilter:any];

    var url = [self URLFor:[graft collectionPath] options:options error:@ref(error)];

    if (url == nil)
        return completion(nil, error);

    var found = [];

    [self all:url into:found completion:function(failed)
    {
        if (failed != nil)
            return completion(nil, failed);

        for (var i = 0; i < wanted.length; i++)
            had[ORMTupleKeyOf(wanted[i][0])] = [];

        for (var i = 0; i < found.length; i++)
        {
            var owner = ORMGraftOwner(found[i], [[graft inverse]]),
                keyed = ORMTupleKeyOf(owner != nil ? ORMJSONOf(owner, [graft ownerKey]) : nil);

            if (had.hasOwnProperty(keyed))
                had[keyed].push(found[i]);
        }

        [self put:graft into:values members:had then:index completion:completion];
    }];
}

/* The graft's members in the page's JSON, then the grafts after it. */
- (void)put:(ORMODataGraft)graft into:(CPArray)values members:(Object)members then:(int)index completion:(Function)completion
{
    var grafted = [];

    for (var i = 0; i < values.length; i++)
        grafted.push([graft graftOnto:values[i] depth:0 members:members]);

    [self graft:grafted from:index + 1 completion:completion];
}

/* A bag the service aggregates: [group, value] for each group, the page's
   where one is given. Refused, its rows from then on. */
- (void)readAppliedBag:(CPString)name applied:(CPDictionary)applied page:(CPArray)page completion:(Function)completion
{
    var error = nil,
        scope = nil;

    if (page != nil && [_request scopesBag:name])
    {
        scope = [_request bag:name filterFor:page error:@ref(error)];

        if (scope == nil)
            return completion(error == nil ? [] : nil, error);
    }

    var apply = [_request applyOfBag:name scope:scope error:@ref(error)],
        options = [[ODataMutableQueryOptions alloc] init];

    [options setApply:apply];

    var url = apply != nil ? [self URLFor:[applied objectForKey:@"collection"] options:options error:@ref(error)] : nil;

    if (url == nil)
        return completion(nil, error);

    var found = [],
        group = [applied objectForKey:@"group"];

    [self all:url into:found completion:function(fetched)
    {
        if (fetched != nil)
        {
            [_request readBagRows:name];

            return [self readBag:name page:page completion:completion];
        }

        var rows = [];

        for (var i = 0; i < found.length; i++)
        {
            var value = ORMJSONOf(found[i], @"Value");

            rows.push([ORMJSONFirst(found[i], group), value == nil ? [CPNull null] : value]);
        }

        completion(rows, nil);
    }];
}

/* The rows of the page that a page join keeps: one request for the joined
   objects' parts, grouped, among the page's values. completion(kept,
   error). */
- (void)keep:(CPArray)rows join:(ORMQueryODataJoin)join completion:(Function)completion
{
    var pairs = [join pairs],
        ourWires = [],
        theirWires = [],
        tuples = [],
        seen = {};

    for (var p = 0; p < pairs.length; p++)
    {
        ourWires.push(pairs[p][0]);
        theirWires.push(pairs[p][1]);
    }

    for (var r = 0; r < rows.length; r++)
    {
        var tuple = ORMODataTupleAt(rows[r], ourWires),
            key = ORMTupleKeyOf(tuple);

        if (!seen.hasOwnProperty(key))
        {
            seen[key] = YES;
            tuples.push(tuple);
        }
    }

    if (tuples.length === 0)
        return completion([], nil);

    var error = nil,
        any = ORMODataTuplesFilter(tuples, theirWires, [join entity], [join mapper], @ref(error)),
        filter = [join joinedFilter] != nil && any != nil ? [ODataExpression binary:@"and" left:[join joinedFilter] right:any error:@ref(error)] : any;

    if ([join check] != nil)
        return [self keep:rows join:join filter:filter completion:completion];

    var keep = filter != nil ? [ODataApplyTransformation filterWithExpression:filter] : nil,
        group = keep != nil ? [ODataApplyTransformation groupByPaths:theirWires aggregates:[] error:@ref(error)] : nil;

    if (group == nil)
        return completion(nil, error);

    var options = [[ODataMutableQueryOptions alloc] init];

    [options setApply:[keep, group]];

    var url = [self URLFor:[join collectionPath] options:options error:@ref(error)];

    if (url == nil)
        return completion(nil, error);

    var found = [];

    [self all:url into:found completion:function(fetched)
    {
        if (fetched != nil)
            return completion(nil, fetched);

        var theirs = {},
            kept = [];

        for (var i = 0; i < found.length; i++)
            theirs[ORMTupleKeyOf(ORMODataTupleAt(found[i], theirWires))] = YES;

        for (var i = 0; i < rows.length; i++)
            if (theirs.hasOwnProperty(ORMTupleKeyOf(ORMODataTupleAt(rows[i], ourWires))))
                kept.push(rows[i]);

        completion(kept, nil);
    }];
}

/* The rows a page join with a check keeps: the joined objects among the
   page's values read whole enough, and each row kept where one of them has
   its values and meets the check, the row's object bound. */
- (void)keep:(CPArray)rows join:(ORMQueryODataJoin)join filter:(ODataExpression)filter completion:(Function)completion
{
    var options = [[join rowOptions] mutableCopy],
        error = nil;

    [options setFilter:filter];

    var url = [self URLFor:[join collectionPath] options:options error:@ref(error)];

    if (url == nil)
        return completion(nil, error);

    var found = [];

    [self all:url into:found completion:function(fetched)
    {
        if (fetched != nil)
            return completion(nil, fetched);

        completion([self rows:rows join:join keptBy:found], nil);
    }];
}

- (CPArray)rows:(CPArray)rows join:(ORMQueryODataJoin)join keptBy:(CPArray)found
{
    var checker = [[ORMODataRows alloc] initWithPlan:nil read:[join entity] mapper:_mapper],
        read = [_request readEntity],
        pairs = [join pairs],
        ourWires = [],
        theirWires = [],
        kept = [];

    for (var p = 0; p < pairs.length; p++)
    {
        ourWires.push(pairs[p][0]);
        theirWires.push(pairs[p][1]);
    }

    for (var r = 0; r < rows.length; r++)
    {
        var ours = ORMTupleKeyOf(ORMODataTupleAt(rows[r], ourWires)),
            bindings = [CPDictionary dictionaryWithObject:ORMODataObjectOf(rows[r], read) forKey:[join outer]];

        for (var i = 0; i < found.length; i++)
        {
            if (ORMTupleKeyOf(ORMODataTupleAt(found[i], theirWires)) === ours
                && [checker holds:[join check] object:ORMODataObjectOf(found[i], [join entity]) bindings:bindings])
            {
                kept.push(rows[r]);
                break;
            }
        }
    }

    return kept;
}

/* The cursors reading the request: its objects a page at a time, the page
   joins' semijoins, each bag and correlated join read for each batch (or
   once, whole), and its checks (docs/CURSORS.md). */
- (id)cursor
{
    var scan = [[ORMODataScan alloc] initWithCursor:self request:_request],
        cursor = scan,
        pageJoins = [_request pageJoins];

    for (var i = 0; i < pageJoins.length; i++)
        cursor = [[ORMODataSemiJoin alloc] initWithInput:cursor join:pageJoins[i] cursor:self];

    var bagNames = [_request bagNames];

    for (var i = 0; i < bagNames.length; i++)
        cursor = [[ORMBindJoinCursor alloc] initWithInput:cursor name:bagNames[i] scope:[_request scopesBag:bagNames[i]] ? ORMODataBatchObjects : nil
                                                     read:[self readerOfBag:bagNames[i]]];

    var wholeJoins = [_request wholeJoins];

    for (var i = 0; i < wholeJoins.length; i++)
        cursor = [[ORMBindJoinCursor alloc] initWithInput:cursor name:[wholeJoins[i] name] scope:[wholeJoins[i] pageScope] != nil ? ORMODataBatchObjects : nil
                                                     read:[self readerOfJoin:wholeJoins[i]]];

    return [[ORMFilterCursor alloc] initWithInput:cursor evaluator:_request];
}

/* What ORMBindJoinCursor calls to read the bag: read(page, done). */
- (Function)readerOfBag:(CPString)name
{
    return function(page, done)
    {
        [self readBag:name page:page completion:done];
    };
}

- (Function)readerOfJoin:(ORMQueryODataJoin)join
{
    return function(page, done)
    {
        [self readJoin:join page:page completion:done];
    };
}

/* The next page of rows: completion(ORMQueryResult, error). */
- (void)nextPage:(int)size completion:(Function)completion
{
    if (_union != nil)
        return [_union nextPage:size completion:completion];

    if (_reader == nil)
    {
        var plan = [_request plan];

        _reader = [[ORMPageReader alloc] initWithInput:[self cursor] evaluator:_request columnTitles:[[plan columns] valueForKey:@"title"]];
        [_reader setObjectsApart:[plan listsTheObjectRead]];
        [_reader setRowsInOrder:[_request rowsInOrder]];
        [_reader setSortColumns:[plan rowSortColumns]];
    }

    [_reader nextPage:size completion:completion];
}

@end

/* A batch's objects: a bag's or a join's scope. */
var ORMODataBatchObjects = function(batch)
{
    return [batch objects];
};

/* The values at each wire path, the first of each. */
var ORMODataTupleAt = function(json, wires)
{
    var tuple = [];

    for (var i = 0; i < wires.length; i++)
        tuple.push(ORMJSONFirst(json, wires[i]));

    return tuple;
};

/* The request's objects, a page at a time: the cursors' leaf. */
@implementation ORMODataScan : CPObject
{
    ORMQueryODataCursor _cursor;
    ORMQueryOData       _request;
    int                 _offset;
    BOOL                _atEnd;
    /* The last object's values in the seek's order; nil, by offset. */
    CPArray             _last;
    BOOL                _byOffset;
}

- (id)initWithCursor:(ORMQueryODataCursor)cursor request:(ORMQueryOData)request
{
    if (self = [super init])
    {
        _cursor = cursor;
        _request = request;
        _offset = 0;
    }

    return self;
}

- (BOOL)atEnd
{
    return _atEnd;
}

/* completion(ORMBatch, error). */
- (void)next:(int)count completion:(Function)completion
{
    if (_atEnd || count === 0)
        return completion([ORMBatch batchWithObjects:[] answers:@{}], nil);

    var seek = [_request seek];

    /* A value of the last is null: read on by offset. */
    if (_last != nil && [seek after:_last] == nil)
        _byOffset = YES;

    [_cursor scan:count offset:_offset after:_byOffset ? nil : _last completion:function(values, more, error)
    {
        [self scanned:values more:more error:error count:count seek:seek completion:completion];
    }];
}

- (void)scanned:(CPArray)values more:(BOOL)more error:(CPError)error count:(int)count seek:(ORMSeek)seek completion:(Function)completion
{
    if (values == nil)
        return completion(nil, error);

    _offset += values.length;
    /* Fewer than asked for is the end, unless the service paged it. */
    _atEnd = values.length < count && !more;

    if (seek != nil && values.length > 0)
        _last = ORMODataTupleAt(values[values.length - 1], [_request seekWire]);

    /* The collections its owners share, put in. */
    [_cursor graft:values completion:function(grafted, failed)
    {
        completion(grafted != nil ? [ORMBatch batchWithObjects:grafted answers:@{}] : nil, failed);
    }];
}

@end

/* The input's objects a page join keeps (docs/CURSORS.md: SemiJoin). */
@implementation ORMODataSemiJoin : CPObject
{
    id                  _input;
    ORMQueryODataJoin   _join;
    ORMQueryODataCursor _cursor;
}

- (id)initWithInput:(id)input join:(ORMQueryODataJoin)join cursor:(ORMQueryODataCursor)cursor
{
    if (self = [super init])
    {
        _input = input;
        _join = join;
        _cursor = cursor;
    }

    return self;
}

- (BOOL)atEnd
{
    return [_input atEnd];
}

- (void)next:(int)count completion:(Function)completion
{
    [_input next:count completion:function(batch, error)
    {
        if (batch == nil || [batch objects].length === 0)
            return completion(batch, error);

        [_cursor keep:[batch objects] join:_join completion:function(kept, failed)
        {
            completion(kept != nil ? [batch batchWithObjects:kept] : nil, failed);
        }];
    }];
}

@end

@implementation ORMPlanPath (ORMQueryOData)

/* The path's keys from the object read; nil for one from what the rows do
   not bind (an enclosing plan's object). */
- (CPArray)keysFromReadWith:(CPDictionary)bound
{
    var base = [self variable] != nil ? [bound objectForKey:[self variable]] : [];

    return base != nil ? base.concat([self keys]) : nil;
}

/* The path as the bag's member sees it: the object read's paths through
   its inverse, the member's (the variable) its own. */
- (ORMPlanPath)pathOfMember:(CPString)variable inverse:(CPString)inverse
{
    if ([self variable] === variable)
        return [ORMPlanPath pathFrom:nil steps:[self steps]];

    if ([self variable] != nil)
        return self;

    return [ORMPlanPath pathFrom:nil steps:[[ORMPlanStep stepWithKey:inverse]].concat([self steps] || [])];
}

@end

@implementation ORMPlanCondition (ORMQueryOData)

/* The keys of each variable the condition binds, from what bound holds,
   added to it. */
- (void)addVariableKeysTo:(CPDictionary)bound
{
    if ([self variable] != nil && [self kind] !== ORMPlanMatches && [self kind] !== ORMPlanNot)
    {
        var collection = [[self path] keysFromReadWith:bound];

        if (collection != nil)
            [bound setObject:collection forKey:[self variable]];
    }

    var operands = [self operands] || [];

    for (var i = 0; i < operands.length; i++)
        [operands[i] addVariableKeysTo:bound];

    [[self operand] addVariableKeysTo:bound];
}

/* The condition as the member sees it; NO in ok for one that cannot be (a
   join on values, among a trail). */
- (ORMPlanCondition)conditionOfMember:(CPString)variable inverse:(CPString)inverse ok:(@ref)ok
{
    if (!@deref(ok))
        return nil;

    var operands = [],
        own = [self operands] || [];

    for (var i = 0; i < own.length; i++)
    {
        var each = [own[i] conditionOfMember:variable inverse:inverse ok:ok];

        if (each != nil)
            operands.push(each);
    }

    var inner = [[self operand] conditionOfMember:variable inverse:inverse ok:ok],
        path = [[self path] pathOfMember:variable inverse:inverse];

    switch ([self kind])
    {
        case ORMPlanAnd:
            return [ORMPlanCondition all:operands];

        case ORMPlanOr:
            return [ORMPlanCondition any:operands];

        case ORMPlanNot:
            return [ORMPlanCondition not:inner];

        case ORMPlanCompare:
            var left = [[self left] valueOfMember:variable inverse:inverse ok:ok],
                right = [[self right] valueOfMember:variable inverse:inverse ok:ok];

            return @deref(ok) ? [ORMPlanCondition compare:left comparison:[self comparison] with:right] : nil;

        case ORMPlanNotNull:
            return [ORMPlanCondition notNull:path];

        case ORMPlanExists:
            return [ORMPlanCondition exists:path variable:[self variable] where:inner];

        case ORMPlanMaybe:
            return [ORMPlanCondition maybe:path variable:[self variable] where:inner];

        case ORMPlanCount:
            return [ORMPlanCondition count:path variable:[self variable] where:inner comparison:[self comparison] number:[self number]];

        case ORMPlanAggregate:
            return [ORMPlanCondition aggregate:[self function] of:[[self valuePath] pathOfMember:variable inverse:inverse] over:path
                                      variable:[self variable] where:inner comparison:[self comparison] constant:[self constant]];

        case ORMPlanIsOf:
            return [ORMPlanCondition isOf:path entity:[self entityName]];

        case ORMPlanSame:
            return [ORMPlanCondition same:path as:[[self otherPath] pathOfMember:variable inverse:inverse]];
    }

    @deref(ok) = NO;

    return nil;
}

/* The variables a join that binds binds, and those bound from them. */
- (void)addJoinedVariablesInside:(BOOL)inside to:(CPMutableSet)variables
{
    var binding = [self kind] === ORMPlanMatches && [self boundVariable] != nil;

    if (binding)
        [variables addObject:[self boundVariable]];
    else if (inside && [self variable] != nil && [self kind] !== ORMPlanMatches)
        [variables addObject:[self variable]];

    var operands = [self operands] || [];

    for (var i = 0; i < operands.length; i++)
        [operands[i] addJoinedVariablesInside:inside to:variables];

    [[self operand] addJoinedVariablesInside:inside || binding to:variables];
}

@end

@implementation ORMPlanValue (ORMQueryOData)

/* Whether $filter cannot say the value: a division, a rounding, a choice,
   or arithmetic over one; a path, a constant, or arithmetic it has (add,
   sub, mul, a minus) of such it says. */
- (BOOL)isBeyondFilter
{
    var operands = [self operands];

    if (operands == nil)
        return NO;

    if ([@"add", @"subtract", @"multiply", @"negate"].indexOf([self function] || @"") === -1)
        return YES;

    for (var i = 0; i < operands.length; i++)
        if ([operands[i] isBeyondFilter])
            return YES;

    return NO;
}

/* The constant as JSON gives it: a number, a boolean, else its text. */
- (id)JSONConstant
{
    var type = [self attributeType] || @"",
        text = [self text] || @"";

    if ((type.indexOf("Integer") === 0 || [@"Decimal", @"Double", @"Float"].indexOf(type) !== -1) && ORMIsNumber(text))
        return Number(text);

    if (type === @"Boolean")
        return [@"true", @"yes", @"1"].indexOf(text.toLowerCase()) !== -1;

    return text;
}

- (ORMPlanValue)valueOfMember:(CPString)variable inverse:(CPString)inverse ok:(@ref)ok
{
    if ([self bag] != nil)
    {
        @deref(ok) = NO;

        return nil;
    }

    if ([self path] != nil)
        return [ORMPlanValue valueAtPath:[[self path] pathOfMember:variable inverse:inverse]];

    var own = [self operands];

    if (own != nil)
    {
        var operands = [];

        for (var i = 0; i < own.length; i++)
        {
            var each = [own[i] valueOfMember:variable inverse:inverse ok:ok];

            if (!@deref(ok))
                return nil;

            operands.push(each);
        }

        return [ORMPlanValue apply:[self function] to:operands];
    }

    return self;
}

@end

@implementation CPEntityDescription (ORMQueryOData)

/* The entity's property of the name; else a subentity's, which a path
   whose casts are left out (a trail) reaches past one. */
- (CPPropertyDescription)orm_propertyNamed:(CPString)key ofSubentity:(@ref)ofSubentity
{
    var property = key != nil ? [[self propertiesByName] objectForKey:key] : nil;

    if (property != nil)
        return property;

    var subentities = [self subentities] || [];

    for (var i = 0; i < subentities.length; i++)
    {
        property = [subentities[i] orm_propertyNamed:key ofSubentity:nil];

        if (property != nil)
        {
            if (ofSubentity)
                @deref(ofSubentity) = YES;

            return property;
        }
    }

    return nil;
}

@end

@implementation ORMODataGraft (ORMQueryOData)

/* The JSON with its owner's members (by ORMTupleKeyOf of its key) put in,
   the owner's copy and those on the way to it; the rest shared. */
- (id)graftOnto:(id)json depth:(int)depth members:(Object)members
{
    if (!ORMJSONIsObject(json))
        return json;

    var copy = Object.assign({}, json);

    if (depth === [self ownerWire].length)
    {
        var key = ORMJSONOf(json, [self ownerKey]),
            keyed = ORMTupleKeyOf(key);

        copy[[self name]] = key != nil && members.hasOwnProperty(keyed) ? members[keyed] : [];

        return copy;
    }

    var name = [self ownerWire][depth],
        inner = ORMJSONOf(json, name);

    if (inner == nil || inner === [CPNull null])
        return json;

    copy[name] = [self graftOnto:inner depth:depth + 1 members:members];

    return copy;
}

@end
