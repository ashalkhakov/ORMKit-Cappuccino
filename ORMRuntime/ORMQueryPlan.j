/*
 * ORMQueryPlan.j
 * ORMKit for Cappuccino
 *
 * Translated from ORMKit's ORMRuntime/ORMQueryPlan.m.
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// A conceptual query planned against a mapped model: what to read, and what
// must hold of it, in the model's entities and properties, said for no
// store in particular. ORMQueryPlanner makes one from an ORMQuery; a
// backend says it in its own terms: ORMQueryInterpreter runs it against a
// Core Data store, in as many fetches as it takes, and ORMQueryOData sends
// it as requests to the service ODataKit makes of the model.
//
//   read Employee
//   where some city.branches as x1 has x1.nr = 52
//   list self (nr)
//
// A plan is a program, as ConQuer-II's are: named sets first, each read by a
// plan of its own and free to use the ones before it, then the set the
// plan reads, whose conditions may use them all.
//
//   let join1 = read Branch where nr = 52
//   read Employee
//   where cityCityname = cityCityname, ... in join1
//
// A plan is data: it is written as a property list and read back
// (-propertyList, +planWithPropertyList:error:), so it can be made where the
// model is edited and run where the store is. Names are the Core Data
// model's: entities, and properties along paths.

@import <Foundation/Foundation.j>

@class ORMPlanDefinition
@class ORMQueryPlan

ORMQueryPlanErrorDomain = @"ORMQueryPlanErrorDomain";

/* operands, all or any of them. */
ORMPlanAnd = 0;
ORMPlanOr = 1;
/* operand does not hold. */
ORMPlanNot = 2;
/* left comparison right: "=", "<>", "<", "<=", ">", ">=". */
ORMPlanCompare = 3;
/* path reaches something: a relationship set, an attribute with a value. */
ORMPlanNotNull = 4;
/* Some member of the collection at path, bound to variable, meets operand
   (nil: any member). */
ORMPlanExists = 5;
/* The members of the collection at path meeting operand (nil: all of them),
   bound to variable, counted: count comparison number. */
ORMPlanCount = 6;
/* function ("sum", "average", "max", "min") of the value at valuePath (from
   variable, each member of the collection at path meeting operand, nil:
   all) comparison constant. */
ORMPlanAggregate = 7;
/* The object at path is of the entity, or of one of its subentities. */
ORMPlanIsOf = 8;
/* The objects at path and otherPath are one. */
ORMPlanSame = 9;
/* The object at path is among those the trail of keys reaches from the
   object read (otherPath, where it is another: an enclosing plan's, o1): a
   node met before, out of the scope it was met in. */
ORMPlanAmong = 10;
/* The values at the pairs' paths, ours and theirs, equal those of some
   object of a set (definition, or an unnamed plan): a join on values no
   relationship makes. With boundVariable, each matching object is bound to
   it and meets operand (nil: any); optional, as a maybe. */
ORMPlanMatches = 11;
/* Maybe: each member of the collection at path (or the object a to-one
   reaches), bound to variable, that meets operand (nil: each); none, and
   the variable unbound, when none does (an outer join). */
ORMPlanMaybe = 12;

/* What Objective-C's %@ says of an object: nil as (null). Shared by the
   runtime's files, as the kind tests below. */
function ORMPlanSaid(object)
{
    if (object == nil)
        return @"(null)";

    return object.isa ? [object description] : String(object);
}

/* What a property list holds, by kind: Objective-C's -isKindOfClass:. */
function ORMPlanIsString(object)
{
    return typeof object === "string";
}

function ORMPlanIsArray(object)
{
    return Array.isArray(object);
}

function ORMPlanIsDictionary(object)
{
    return object != nil && object.isa != nil && [object isKindOfClass:[CPDictionary class]];
}

function ORMPlanIsNumber(object)
{
    return typeof object === "number" || typeof object === "boolean";
}

/* -boolValue of a property list's value: nil is NO. */
function ORMPlanBool(object)
{
    return object === true || (typeof object === "number" && object !== 0);
}

/* Whether the list has the string. */
function ORMPlanIn(list, object)
{
    return ORMPlanIsString(object) && list.indexOf(object) !== -1;
}

/* A name a Core Data model can have, or a variable a plan binds: a letter
   or underscore, then letters, digits and underscores. */
var ORMPlanIsName = function(name)
{
    return typeof name === "string" && name.length > 0 && name.length <= 128 && /^[A-Za-z_][A-Za-z0-9_]*$/.test(name);
};

var ORMPlanComparisons = function()
{
    return [@"=", @"<>", @"<", @"<=", @">", @">="];
};

var ORMPlanFunctions = function()
{
    return [@"sum", @"average", @"max", @"min"];
};

var ORMPlanKindNames = function()
{
    return [@"all", @"any", @"not", @"compare", @"notNull", @"exists", @"count", @"aggregate", @"isOf", @"same", @"among",
            @"matches", @"maybe"];
};

/* The descriptions of the objects, in order. */
function ORMPlanDescriptions(objects)
{
    var descriptions = [];

    for (var i = 0; i < [objects count]; i++)
        descriptions.push(ORMPlanSaid(objects[i]));

    return descriptions;
}

#pragma mark Steps and paths

/* A step along a path: a property, by name, or a cast to a subentity, which
   reading the subentity's own properties takes where a store asks for it
   (OData). One of the two is set. */
@implementation ORMPlanStep : CPObject
{
    CPString _key        @accessors(readonly, getter=key);
    CPString _entityName @accessors(readonly, getter=entityName);
}

+ (id)stepWithKey:(CPString)key
{
    var step = [[self alloc] init];
    step._key = key;
    return step;
}

+ (id)stepAsEntity:(CPString)entityName
{
    var step = [[self alloc] init];
    step._entityName = entityName;
    return step;
}

- (id)copy
{
    return self;
}

- (BOOL)isEqual:(id)other
{
    return [other isKindOfClass:[ORMPlanStep class]] && [[self description] isEqualToString:[other description]];
}

- (CPString)description
{
    return _key != nil ? _key : @"(" + _entityName + @")";
}

@end

/* An object or a value: reached from a variable a condition binds (nil: the
   object read) through properties. */
@implementation ORMPlanPath : CPObject
{
    CPString _variable @accessors(readonly, getter=variable);
    CPArray  _steps    @accessors(readonly, getter=steps);
}

+ (id)pathFrom:(CPString)variable steps:(CPArray)steps
{
    var path = [[self alloc] init];
    path._variable = variable;
    path._steps = steps ? [steps copy] : [];
    return path;
}

+ (id)pathFrom:(CPString)variable keys:(CPArray)keys
{
    var steps = [];

    for (var i = 0; i < [keys count]; i++)
        steps.push([ORMPlanStep stepWithKey:keys[i]]);

    return [self pathFrom:variable steps:steps];
}

- (id)copy
{
    return self;
}

/* The properties, casts left out: "city.branches". */
- (CPArray)keys
{
    var keys = [];

    for (var i = 0; i < [_steps count]; i++)
        if ([_steps[i] key] != nil)
            keys.push([_steps[i] key]);

    return keys;
}

- (ORMPlanPath)pathByAddingKey:(CPString)key
{
    return [ORMPlanPath pathFrom:_variable steps:[_steps arrayByAddingObject:[ORMPlanStep stepWithKey:key]]];
}

- (ORMPlanPath)pathByAddingCast:(CPString)entityName
{
    return [ORMPlanPath pathFrom:_variable steps:[_steps arrayByAddingObject:[ORMPlanStep stepAsEntity:entityName]]];
}

- (BOOL)isEqual:(id)other
{
    return [other isKindOfClass:[ORMPlanPath class]] && [[self description] isEqualToString:[other description]];
}

- (CPString)description
{
    var parts = [];

    if (_variable != nil)
        parts.push(_variable);

    for (var i = 0; i < [_steps count]; i++)
        parts.push([_steps[i] description]);

    return [parts count] > 0 ? [parts componentsJoinedByString:@"."] : @"self";
}

@end

/* A path's value, a constant, or an aggregate. A constant has its text as
   the query has it, and the Core Data attribute type it is of ("Integer
   64", "String", "Boolean", "Date", ...), which a backend reads it as. */
@implementation ORMPlanValue : CPObject
{
    ORMPlanPath       _path                  @accessors(readonly, getter=path);
    CPString          _text                  @accessors(readonly, getter=text);
    CPString          _attributeType         @accessors(readonly, getter=attributeType);
    CPString          _parameterName         @accessors(readonly, getter=parameterName);
    CPString          _function              @accessors(readonly, getter=function);
    ORMPlanDefinition _bag                   @accessors(readonly, getter=bag);
    CPString          _column                @accessors(readonly, getter=column);
    CPString          _groupColumn           @accessors(readonly, getter=groupColumn);
    ORMPlanPath       _groupPath             @accessors(readonly, getter=groupPath);
    CPArray           _alsoColumns           @accessors(readonly, getter=alsoColumns);
    CPArray           _alsoValues            @accessors(readonly, getter=alsoValues);
    CPString          _windowColumn          @accessors(readonly, getter=windowColumn);
    CPString          _windowComparison      @accessors(readonly, getter=windowComparison);
    ORMPlanValue      _windowValue           @accessors(readonly, getter=windowValue);
    CPString          _windowOtherComparison @accessors(readonly, getter=windowOtherComparison);
    ORMPlanValue      _windowOtherValue      @accessors(readonly, getter=windowOtherValue);
    CPString          _membersKey            @accessors(readonly, getter=membersKey);
    CPArray           _operands              @accessors(readonly, getter=operands);
}

+ (id)valueAtPath:(ORMPlanPath)path
{
    var value = [[self alloc] init];
    value._path = path;
    return value;
}

+ (id)constant:(CPString)text type:(CPString)attributeType
{
    var value = [[self alloc] init];
    value._text = text != nil ? text : @"";
    value._attributeType = attributeType != nil ? attributeType : @"String";
    return value;
}

/* A constant not known yet: a parameter, its value given where the plan is
   run (a form's object, the vehicle its choices are for). Its text nil
   until -[ORMQueryPlan planBinding:error:] puts the value in its place. */
+ (id)parameter:(CPString)name type:(CPString)attributeType
{
    var value = [[self alloc] init];
    value._parameterName = name;
    value._attributeType = attributeType != nil ? attributeType : @"String";
    return value;
}

/* An aggregate of a bag the plan defines, as ConQuer-II's are: function
   ("count", "sum", "average", "max", "min"; also "value" and "distinct") of
   the column for the node aggregated, over the bag's tuples whose column
   for the group node is what is at groupPath. */
+ (id)aggregate:(CPString)aFunction of:(CPString)column in:(ORMPlanDefinition)bag where:(CPString)groupColumn is:(ORMPlanPath)groupPath
{
    var value = [[self alloc] init];
    value._function = aFunction;
    value._column = column;
    value._bag = bag;
    value._groupColumn = groupColumn;
    value._groupPath = groupPath;
    return value;
}

/* An aggregate for several nodes: of the group's tuples, those whose other
   columns are the values given too. */
+ (id)aggregate:(CPString)aFunction of:(CPString)column in:(ORMPlanDefinition)bag where:(CPString)groupColumn is:(ORMPlanPath)groupPath
           also:(CPArray)columns are:(CPArray)values
{
    var value = [self aggregate:aFunction of:column in:bag where:groupColumn is:groupPath];
    value._alsoColumns = [columns count] > 0 ? [columns copy] : nil;
    value._alsoValues = [columns count] > 0 ? [values copy] : nil;
    return value;
}

/* An aggregate over a window: of the group's tuples, those whose column for
   a node compares ("<", "<=", ">", ">=") with the value of the object
   here. */
+ (id)aggregate:(CPString)aFunction of:(CPString)column in:(ORMPlanDefinition)bag where:(CPString)groupColumn is:(ORMPlanPath)groupPath
         window:(CPString)windowColumn comparison:(CPString)comparison than:(ORMPlanValue)than
{
    var value = [self aggregate:aFunction of:column in:bag where:groupColumn is:groupPath];
    value._windowColumn = windowColumn;
    value._windowComparison = comparison;
    value._windowValue = than;
    return value;
}

- (ORMPlanValue)windowCopy
{
    var value = [ORMPlanValue aggregate:_function of:_column in:_bag where:_groupColumn is:_groupPath
                                 window:_windowColumn comparison:_windowComparison than:_windowValue];
    value._windowOtherComparison = _windowOtherComparison;
    value._windowOtherValue = _windowOtherValue;
    value._alsoColumns = _alsoColumns;
    value._alsoValues = _alsoValues;
    value._membersKey = _membersKey;
    return value;
}

/* The to-many from the partition to its members ("records"). */
- (id)valueOfMembers:(CPString)key
{
    var value = [self windowCopy];
    value._membersKey = key;
    return value;
}

/* A window between two bounds: the same aggregate with its other bound. */
- (id)valueBoundedAlso:(CPString)comparison than:(ORMPlanValue)than
{
    var value = [self windowCopy];
    value._windowOtherComparison = comparison;
    value._windowOtherValue = than;
    return value;
}

/* A window within each partition's tuples whose other columns are the
   values given too. */
- (id)valueAlso:(CPArray)columns are:(CPArray)values
{
    var value = [self windowCopy];
    value._alsoColumns = [columns count] > 0 ? [columns copy] : nil;
    value._alsoValues = [columns count] > 0 ? [values copy] : nil;
    return value;
}

/* A value computed from others: the function ("add", "subtract",
   "multiply", "divide", "negate", "round", "floor", "ceil", "abs", "min",
   "max", "coalesce") of the operands' values. */
+ (id)apply:(CPString)aFunction to:(CPArray)operands
{
    var value = [[self alloc] init];
    value._function = aFunction;
    value._operands = operands ? [operands copy] : [];
    return value;
}

/* The paths it reads: its own, its operands', an aggregate's group's. */
- (CPArray)paths
{
    var paths = [];

    if (_path != nil)
        paths.push(_path);

    if (_groupPath != nil)
        paths.push(_groupPath);

    var operands = (_operands || []).concat(_alsoValues || []);

    for (var i = 0; i < operands.length; i++)
        [paths addObjectsFromArray:[operands[i] paths]];

    if (_windowValue != nil)
        [paths addObjectsFromArray:[_windowValue paths]];

    if (_windowOtherValue != nil)
        [paths addObjectsFromArray:[_windowOtherValue paths]];

    return paths;
}

/* Whether it, or one of its operands, is an aggregate of a bag. */
- (BOOL)usesBag
{
    if (_bag != nil)
        return YES;

    for (var i = 0; i < [_operands count]; i++)
        if ([_operands[i] usesBag])
            return YES;

    return NO;
}

- (id)copy
{
    return self;
}

- (CPString)description
{
    if (_path != nil)
        return [_path description];

    if (_operands != nil)
        return _function + @"(" + [ORMPlanDescriptions(_operands) componentsJoinedByString:@", "] + @")";

    if (_bag != nil)
    {
        var of = _column != nil ? _function + @" of " + ORMPlanSaid([_bag columnTitleOf:_column]) : _function,
            where = ORMPlanSaid([_bag columnTitleOf:_groupColumn]) + @" is " + ORMPlanSaid(_groupPath);

        for (var i = 0; i < [_alsoColumns count]; i++)
            where += @", " + ORMPlanSaid([_bag columnTitleOf:_alsoColumns[i]]) + @" is " + ORMPlanSaid(_alsoValues[i]);

        if (_windowColumn != nil)
            where += @", " + ORMPlanSaid([_bag columnTitleOf:_windowColumn]) + @" " + _windowComparison + @" " + ORMPlanSaid(_windowValue);

        if (_windowOtherComparison != nil)
            where += @", " + ORMPlanSaid([_bag columnTitleOf:_windowColumn]) + @" " + _windowOtherComparison + @" " + ORMPlanSaid(_windowOtherValue);

        return of + @" in " + [_bag name] + @" where " + where;
    }

    if (_parameterName != nil)
        return @"$" + _parameterName;

    var quoted = _attributeType === @"String" || _attributeType === @"Date";

    return quoted ? @"'" + _text.replace(/'/g, "''") + @"'" : _text;
}

@end

#pragma mark Conditions

@implementation ORMPlanCondition : CPObject
{
    int               _kind          @accessors(property=kind);
    CPArray           _operands      @accessors(property=operands);
    ORMPlanCondition  _operand       @accessors(property=operand);
    ORMPlanValue      _left          @accessors(property=left);
    ORMPlanValue      _right         @accessors(property=right);
    CPString          _comparison    @accessors(property=comparison);
    ORMPlanPath       _path          @accessors(property=path);
    ORMPlanPath       _otherPath     @accessors(property=otherPath);
    CPString          _variable      @accessors(property=variable);
    unsigned          _number        @accessors(property=number);
    CPString          _function      @accessors(property=function);
    ORMPlanPath       _valuePath     @accessors(property=valuePath);
    ORMPlanValue      _constant      @accessors(property=constant);
    CPString          _entityName    @accessors(property=entityName);
    CPArray           _trail         @accessors(property=trail);
    ORMQueryPlan      _plan;
    ORMPlanDefinition _definition    @accessors(property=definition);
    CPArray           _pairs         @accessors(property=pairs);
    CPString          _boundVariable @accessors(property=boundVariable);
    BOOL              _isOptional    @accessors(property=isOptional);
}

/* Matches': the set's plan, its definition's where it is one. */
- (ORMQueryPlan)plan
{
    return _definition != nil ? [_definition plan] : _plan;
}

- (void)setPlan:(ORMQueryPlan)plan
{
    _plan = plan;
}

+ (id)ofKind:(int)kind
{
    var condition = [[self alloc] init];
    [condition setKind:kind];
    [condition setNumber:0];
    [condition setIsOptional:NO];
    return condition;
}

+ (id)all:(CPArray)operands
{
    var condition = [self ofKind:ORMPlanAnd];
    [condition setOperands:operands];
    return condition;
}

+ (id)any:(CPArray)operands
{
    var condition = [self ofKind:ORMPlanOr];
    [condition setOperands:operands];
    return condition;
}

+ (id)not:(ORMPlanCondition)operand
{
    var condition = [self ofKind:ORMPlanNot];
    [condition setOperand:operand];
    return condition;
}

+ (id)compare:(ORMPlanValue)left comparison:(CPString)comparison with:(ORMPlanValue)right
{
    var condition = [self ofKind:ORMPlanCompare];
    [condition setLeft:left];
    [condition setComparison:comparison];
    [condition setRight:right];
    return condition;
}

+ (id)notNull:(ORMPlanPath)path
{
    var condition = [self ofKind:ORMPlanNotNull];
    [condition setPath:path];
    return condition;
}

+ (id)exists:(ORMPlanPath)collection variable:(CPString)variable where:(ORMPlanCondition)operand
{
    var condition = [self ofKind:ORMPlanExists];
    [condition setPath:collection];
    [condition setVariable:variable];
    [condition setOperand:operand];
    return condition;
}

+ (id)maybe:(ORMPlanPath)collection variable:(CPString)variable where:(ORMPlanCondition)operand
{
    var condition = [self ofKind:ORMPlanMaybe];
    [condition setPath:collection];
    [condition setVariable:variable];
    [condition setOperand:operand];
    return condition;
}

+ (id)count:(ORMPlanPath)collection variable:(CPString)variable where:(ORMPlanCondition)operand
 comparison:(CPString)comparison number:(unsigned)number
{
    var condition = [self ofKind:ORMPlanCount];
    [condition setPath:collection];
    [condition setVariable:variable];
    [condition setOperand:operand];
    [condition setComparison:comparison];
    [condition setNumber:number];
    return condition;
}

+ (id)aggregate:(CPString)aFunction of:(ORMPlanPath)valuePath over:(ORMPlanPath)collection variable:(CPString)variable
          where:(ORMPlanCondition)operand comparison:(CPString)comparison constant:(ORMPlanValue)constant
{
    var condition = [self ofKind:ORMPlanAggregate];
    [condition setFunction:aFunction];
    [condition setValuePath:valuePath];
    [condition setPath:collection];
    [condition setVariable:variable];
    [condition setOperand:operand];
    [condition setComparison:comparison];
    [condition setConstant:constant];
    return condition;
}

+ (id)isOf:(ORMPlanPath)path entity:(CPString)entityName
{
    var condition = [self ofKind:ORMPlanIsOf];
    [condition setPath:path];
    [condition setEntityName:entityName];
    return condition;
}

+ (id)same:(ORMPlanPath)path as:(ORMPlanPath)otherPath
{
    var condition = [self ofKind:ORMPlanSame];
    [condition setPath:path];
    [condition setOtherPath:otherPath];
    return condition;
}

+ (id)among:(ORMPlanPath)path trail:(CPArray)keys
{
    var condition = [self ofKind:ORMPlanAmong];
    [condition setPath:path];
    [condition setTrail:keys];
    return condition;
}

/* Each pair: [ our path, their path, from the object plan reads ]. */
+ (id)matches:(ORMQueryPlan)plan pairs:(CPArray)pairs
{
    return [self matches:plan pairs:pairs outer:nil];
}

/* The same, plan naming the object this one reads as outer. */
+ (id)matches:(ORMQueryPlan)plan pairs:(CPArray)pairs outer:(CPString)variable
{
    var condition = [self ofKind:ORMPlanMatches];
    [condition setPlan:plan];
    [condition setPairs:pairs];
    [condition setVariable:variable];
    return condition;
}

/* The same of a set the plan defines, by its name. */
+ (id)matchesDefinition:(ORMPlanDefinition)definition pairs:(CPArray)pairs outer:(CPString)variable
{
    var condition = [self ofKind:ORMPlanMatches];
    [condition setDefinition:definition];
    [condition setPairs:pairs];
    [condition setVariable:variable];
    return condition;
}

/* The same, each matching object bound to variable and meeting the
   condition (nil: any); optional: or none. */
+ (id)matchesDefinition:(ORMPlanDefinition)definition pairs:(CPArray)pairs binding:(CPString)variable
                  where:(ORMPlanCondition)condition optional:(BOOL)optional
{
    var matches = [self matchesDefinition:definition pairs:pairs outer:nil];
    [matches setBoundVariable:variable];
    [matches setOperand:condition];
    [matches setIsOptional:optional];
    return matches;
}

/* The trail from another object than the one read: an enclosing plan's. */
+ (id)among:(ORMPlanPath)path trail:(CPArray)keys from:(ORMPlanPath)base
{
    var condition = [self among:path trail:keys];
    [condition setOtherPath:base];
    return condition;
}

/* The variables the condition names that it does not bind itself: those
   bound around it, or an enclosing plan's object. */
- (CPSet)freeVariables
{
    var free = [CPSet set];

    for (var i = 0; i < [_operands count]; i++)
        [free unionSet:[_operands[i] freeVariables]];

    [_path addVariableTo:free];
    [_otherPath addVariableTo:free];

    var paths = (_left ? [_left paths] : []).concat(_right ? [_right paths] : []);

    for (var i = 0; i < paths.length; i++)
        [paths[i] addVariableTo:free];

    for (var i = 0; i < [_pairs count]; i++)
        [[_pairs[i] firstObject] addVariableTo:free];

    if (_kind === ORMPlanMatches)
    {
        /* The plan's own: what it names of this one, but its outer name. */
        var condition = [[self plan] condition],
            inner = [CPSet setWithSet:condition ? [condition freeVariables] : [CPSet set]];

        if (_variable != nil)
            [inner removeObject:_variable];

        [free unionSet:inner];

        /* What is asked of the object it binds. */
        var bound = [CPSet setWithSet:_operand ? [_operand freeVariables] : [CPSet set]];

        if (_boundVariable != nil)
            [bound removeObject:_boundVariable];

        [free unionSet:bound];
        return free;
    }

    if (_operand != nil)
    {
        var inner = [CPSet setWithSet:[_operand freeVariables]];

        [_valuePath addVariableTo:inner];

        if (_kind !== ORMPlanNot && _variable != nil)
            [inner removeObject:_variable];

        [free unionSet:inner];
    }

    return free;
}

/* The same, its operands or its operand others. */
- (ORMPlanCondition)conditionWithOperands:(CPArray)operands operand:(ORMPlanCondition)operand
{
    var made = [ORMPlanCondition ofKind:_kind];
    [made setOperands:operands];
    [made setOperand:operand];
    [made setLeft:_left];
    [made setRight:_right];
    [made setComparison:_comparison];
    [made setPath:_path];
    [made setOtherPath:_otherPath];
    [made setVariable:_variable];
    [made setNumber:_number];
    [made setFunction:_function];
    [made setValuePath:_valuePath];
    [made setConstant:_constant];
    [made setEntityName:_entityName];
    [made setTrail:_trail];
    [made setPlan:_plan];
    [made setDefinition:_definition];
    [made setPairs:_pairs];
    [made setBoundVariable:_boundVariable];
    [made setIsOptional:_isOptional];
    return made;
}

/* Whether it is a maybe: it binds a variable, a member or none, and holds
   either way. */
- (CPString)maybeVariable
{
    if (_kind === ORMPlanMaybe)
        return _variable;

    return _kind === ORMPlanMatches && _isOptional ? _boundVariable : nil;
}

/* The maybes it has where one can go: through ands, and what a some, a
   maybe or a join asks of its member. */
- (void)collectMaybes:(CPArray)maybes
{
    if ([self maybeVariable] != nil)
        maybes.push(self);

    if (_kind === ORMPlanAnd)
    {
        for (var i = 0; i < [_operands count]; i++)
            [_operands[i] collectMaybes:maybes];
    }
    else if (_kind === ORMPlanExists || _kind === ORMPlanMaybe || _kind === ORMPlanMatches)
        [_operand collectMaybes:maybes];
}

/* The same without the one given, where it goes; nil where nothing is left
   of it. */
- (ORMPlanCondition)conditionWithout:(ORMPlanCondition)gone
{
    if (self === gone)
        return nil;

    if (_kind === ORMPlanAnd)
    {
        var left = [],
            changed = NO;

        for (var i = 0; i < [_operands count]; i++)
        {
            var operand = _operands[i],
                kept = [operand conditionWithout:gone];

            changed = changed || kept !== operand;

            if (kept != nil)
                left.push(kept);
        }

        if (!changed)
            return self;

        if ([left count] < 2)
            return [left firstObject];

        return [self conditionWithOperands:left operand:nil];
    }

    if ((_kind === ORMPlanExists || _kind === ORMPlanMaybe || _kind === ORMPlanMatches) && _operand != nil)
    {
        var kept = [_operand conditionWithout:gone];
        return kept === _operand ? self : [self conditionWithOperands:_operands operand:kept];
    }

    return self;
}

/* The same without the maybes no one needs: a maybe (or an optional join
   binding what it matches) whose variable nothing else names, neither the
   rest of the condition nor used. Only through ands and what a some, a
   maybe or a join asks of its member. nil where nothing is left. */
- (ORMPlanCondition)conditionWithoutUnusedMaybes:(CPSet)used
{
    var condition = self,
        dropped = YES;

    /* One gone, another may be named by nothing but it: again. */
    while (dropped && condition != nil)
    {
        dropped = NO;

        var maybes = [];

        [condition collectMaybes:maybes];

        for (var i = 0; i < maybes.length; i++)
        {
            var maybe = maybes[i],
                /* It goes with what it asks of its member: nothing it binds
                   may be needed. */
                bound = [maybe boundVariables];

            if ([bound intersectsSet:used])
                continue;

            var without = [condition conditionWithout:maybe];

            if (without == nil || ![[without freeVariables] intersectsSet:bound])
            {
                condition = without;
                dropped = YES;
                break;
            }
        }
    }

    return condition;
}

/* The variables it binds, and those under it. */
- (CPSet)boundVariables
{
    var bound = [CPSet set];

    if ((_kind === ORMPlanExists || _kind === ORMPlanMaybe) && _variable != nil)
        [bound addObject:_variable];

    if (_kind === ORMPlanMatches && _boundVariable != nil)
        [bound addObject:_boundVariable];

    for (var i = 0; i < [_operands count]; i++)
        [bound unionSet:[_operands[i] boundVariables]];

    if (_operand != nil)
        [bound unionSet:[_operand boundVariables]];

    return bound;
}

/* An exists', a count's or an aggregate's equality on its member: [ the
   member's key, the value it equals, the subtype the key is of or null ],
   where that value names nothing the condition binds; nil for none. */
- (CPArray)memberProbe
{
    if ((_kind !== ORMPlanExists && _kind !== ORMPlanCount && _kind !== ORMPlanAggregate && _kind !== ORMPlanMaybe)
        || _variable == nil || _operand == nil || !([[_path steps] count] > 0))
        return nil;

    var conjuncts = [_operand kind] === ORMPlanAnd ? [_operand operands] : [_operand],
        bound = [self boundVariables];

    for (var i = 0; i < [conjuncts count]; i++)
    {
        var each = conjuncts[i];

        if ([each kind] !== ORMPlanCompare || [each comparison] !== @"=" || [each left] == nil || [each right] == nil)
            continue;

        var sidesList = [[[each left], [each right]], [[each right], [each left]]];

        for (var s = 0; s < sidesList.length; s++)
        {
            var path = [sidesList[s][0] path],
                theirs = sidesList[s][1],
                steps = [path steps],
                cast = [steps count] > 1 ? steps[[steps count] - 2] : nil;

            if (path == nil || [path variable] !== _variable || [[path keys] count] !== 1
                || [[steps lastObject] key] == nil || ([steps count] > 1 && [cast entityName] == nil))
                continue;

            var invariant = YES,
                used = [theirs paths];

            for (var u = 0; u < used.length; u++)
                invariant = invariant && ([used[u] variable] == nil || ![bound containsObject:[used[u] variable]]);

            if (invariant)
                return [[[path keys] firstObject], theirs, cast && [cast entityName] != nil ? [cast entityName] : [CPNull null]];
        }
    }

    return nil;
}

- (id)copy
{
    return self;
}

- (BOOL)isCompound
{
    return _kind === ORMPlanAnd || _kind === ORMPlanOr;
}

- (CPString)wrapped
{
    return [self isCompound] ? @"(" + [self description] + @")" : [self description];
}

- (CPString)description
{
    switch (_kind)
    {
        case ORMPlanAnd:
        case ORMPlanOr:
            var parts = [];

            for (var i = 0; i < [_operands count]; i++)
                parts.push([_operands[i] wrapped]);

            return [parts componentsJoinedByString:_kind === ORMPlanAnd ? @" and " : @" or "];

        case ORMPlanNot:
            return @"not (" + ORMPlanSaid(_operand) + @")";

        case ORMPlanCompare:
            return ORMPlanSaid(_left) + @" " + ORMPlanSaid(_comparison) + @" " + ORMPlanSaid(_right);

        case ORMPlanNotNull:
            return ORMPlanSaid(_path) + @" is set";

        case ORMPlanExists:
            return _operand != nil ? @"some " + ORMPlanSaid(_path) + @" as " + ORMPlanSaid(_variable) + @" has " + [_operand wrapped]
                                   : @"some " + ORMPlanSaid(_path);

        case ORMPlanMaybe:
            return _operand != nil ? @"maybe " + ORMPlanSaid(_path) + @" as " + ORMPlanSaid(_variable) + @" has " + [_operand wrapped]
                                   : @"maybe " + ORMPlanSaid(_path) + @" as " + ORMPlanSaid(_variable);

        case ORMPlanCount:
            return _operand != nil ? @"number of " + ORMPlanSaid(_path) + @" as " + ORMPlanSaid(_variable) + @" having "
                                       + [_operand wrapped] + @" " + ORMPlanSaid(_comparison) + @" " + _number
                                   : @"number of " + ORMPlanSaid(_path) + @" " + ORMPlanSaid(_comparison) + @" " + _number;

        case ORMPlanAggregate:
            return ORMPlanSaid(_function) + @" of " + ORMPlanSaid(_valuePath) + @" over " + ORMPlanSaid(_path) + @" as "
                + ORMPlanSaid(_variable) + (_operand != nil ? @" having " + [_operand wrapped] : @"") + @" "
                + ORMPlanSaid(_comparison) + @" " + ORMPlanSaid(_constant);

        case ORMPlanIsOf:
            return ORMPlanSaid(_path) + @" is a " + ORMPlanSaid(_entityName);

        case ORMPlanSame:
            return ORMPlanSaid(_path) + @" is " + ORMPlanSaid(_otherPath);

        case ORMPlanAmong:
            var trail = [];

            if (_otherPath != nil)
                trail.push([_otherPath description]);

            [trail addObjectsFromArray:_trail || []];

            return ORMPlanSaid(_path) + @" is among " + ([trail count] > 0 ? [trail componentsJoinedByString:@"."] : @"self");

        case ORMPlanMatches:
            var pairs = [];

            for (var i = 0; i < [_pairs count]; i++)
                pairs.push(ORMPlanSaid([_pairs[i] firstObject]) + @" = " + ORMPlanSaid([_pairs[i] lastObject]));

            if (_boundVariable != nil)
                return (_isOptional ? @"maybe" : @"some") + @" " + _boundVariable + @" in "
                    + ([_definition name] != nil ? [_definition name] : @"[a plan]") + @" with "
                    + [pairs componentsJoinedByString:@", "] + (_operand != nil ? @" has " + [_operand wrapped] : @"");

            if (_definition != nil)
                return [pairs componentsJoinedByString:@", "] + @" in " + ORMPlanSaid([_definition name])
                    + (_variable != nil ? @" (" + _variable + @" is this)" : @"");

            return [pairs componentsJoinedByString:@", "] + @" match [" + (_variable != nil ? _variable + @" is this; " : @"")
                + [[[[self plan] text] componentsSeparatedByString:@"\n"] componentsJoinedByString:@"; "] + @"]";
    }

    return @"";
}

@end

#pragma mark Definitions

/* A set a plan names (ConQuer-II's named subquery): the objects its own plan
   reads. Its parameters are what that plan names of the plans using it. */
@implementation ORMPlanDefinition : CPObject
{
    CPString     _name @accessors(readonly, getter=name);
    ORMQueryPlan _plan @accessors(readonly, getter=plan);
}

+ (id)definitionNamed:(CPString)name plan:(ORMQueryPlan)plan
{
    var definition = [[self alloc] init];
    definition._name = name;
    definition._plan = plan;
    return definition;
}

- (id)copy
{
    return self;
}

/* The variables its plan names that it does not bind itself, sorted. */
- (CPArray)parameters
{
    var condition = [_plan condition],
        free = condition ? [condition freeVariables] : [CPSet set];

    return [[free allObjects] sortedArrayUsingSelector:@selector(compare:)];
}

/* "let join1 = read Branch where nr = 52"; with its parameters,
   "let join1(o1) = ...". */
- (CPString)description
{
    var parameters = [self parameters];

    return @"let " + _name + ([parameters count] > 0 ? @"(" + [parameters componentsJoinedByString:@", "] + @")" : @"")
        + @" = " + [[[_plan text] componentsSeparatedByString:@"\n"] componentsJoinedByString:@" "];
}

@end

#pragma mark Columns, sorts, plans

/* A ticked node: its title, the query node, and where it is; and the same
   as a trail of keys from the object read. An entity's by its identifier's
   key, where it has one. */
@implementation ORMPlanColumn : CPObject
{
    CPString     _title           @accessors(readonly, getter=title);
    CPString     _nodeId          @accessors(readonly, getter=nodeId);
    ORMPlanPath  _path            @accessors(readonly, getter=path);
    CPArray      _trail           @accessors(readonly, getter=trail);
    CPString     _identifierKey   @accessors(readonly, getter=identifierKey);
    /* An entity's column where no one attribute identifies it: the key
       paths, from the column's object, to the values that do. Set once, as
       the planner makes the column. */
    CPArray      _identifierParts @accessors(property=identifierParts);
    ORMPlanValue _value           @accessors(readonly, getter=value);
}

+ (id)columnTitled:(CPString)title node:(CPString)nodeId path:(ORMPlanPath)path trail:(CPArray)trail identifier:(CPString)identifierKey
{
    var column = [[self alloc] init];
    column._title = title;
    column._nodeId = nodeId;
    column._path = path;
    column._trail = trail != nil ? [trail copy] : [path keys];
    column._identifierKey = identifierKey;
    return column;
}

/* A column from the object read: its trail is its path's keys. */
+ (id)columnTitled:(CPString)title node:(CPString)nodeId path:(ORMPlanPath)path identifier:(CPString)identifierKey
{
    return [self columnTitled:title node:nodeId path:path trail:[path keys] identifier:identifierKey];
}

- (id)copy
{
    return self;
}

/* A column computed for each object read, not read from a path. */
+ (id)columnTitled:(CPString)title node:(CPString)nodeId value:(ORMPlanValue)value
{
    var column = [[self alloc] init];
    column._title = title;
    column._nodeId = nodeId;
    column._value = value;
    return column;
}

/* The path to the column's value: the path, and the identifier's key; nil
   for a computed column. */
- (ORMPlanPath)valuePath
{
    if (_value != nil)
        return nil;

    return _identifierKey != nil ? [_path pathByAddingKey:_identifierKey] : _path;
}

/* The column's value from the object at its value path: the object, or the
   list of its identifying parts' values (CPNull where one is missing).
   valueAt(object, keys) answers a value. */
- (id)valueOf:(id)object at:(Function)valueAt
{
    if (!([_identifierParts count] > 0) || object == nil || object === [CPNull null])
        return object;

    var values = [];

    for (var i = 0; i < [_identifierParts count]; i++)
    {
        var value = valueAt(object, _identifierParts[i]);
        values.push(value != nil ? value : [CPNull null]);
    }

    return values;
}

- (CPString)description
{
    if (_value != nil)
        return [_value description];

    if ([_identifierParts count] > 0)
    {
        var parts = [];

        for (var i = 0; i < [_identifierParts count]; i++)
            parts.push([_identifierParts[i] componentsJoinedByString:@"."]);

        return ORMPlanSaid(_path) + @" (" + [parts componentsJoinedByString:@", "] + @")";
    }

    return _identifierKey != nil ? ORMPlanSaid(_path) + @" (" + _identifierKey + @")" : ORMPlanSaid(_path);
}

@end

@implementation ORMPlanSort : CPObject
{
    ORMPlanPath _path      @accessors(readonly, getter=path);
    CPString    _nodeId    @accessors(readonly, getter=nodeId);
    BOOL        _ascending @accessors(readonly, getter=ascending);
}

+ (id)sortBy:(ORMPlanPath)path ascending:(BOOL)ascending
{
    var sort = [[self alloc] init];
    sort._path = path;
    sort._ascending = !!ascending;
    return sort;
}

/* By a column's value, its node's id: the rows sorted once read
   (-[ORMQueryPlan rowSorts]). */
+ (id)sortByColumnOf:(CPString)nodeId ascending:(BOOL)ascending
{
    var sort = [[self alloc] init];
    sort._nodeId = nodeId;
    sort._ascending = !!ascending;
    return sort;
}

- (id)copy
{
    return self;
}

- (CPString)description
{
    return (_path != nil ? [_path description] : @"column of " + (_nodeId != nil ? _nodeId : @"?")) + @" "
        + (_ascending ? @"ascending" : @"descending");
}

@end

/* Whether the path starts with the prefix. */
var ORMHasPrefix = function(path, prefix)
{
    return [path count] >= [prefix count] && [[path subarrayWithRange:CPMakeRange(0, [prefix count])] isEqualToArray:prefix];
};

/* Trails in the order of their dotted names. */
var ORMCompareTrails = function(a, b, context)
{
    return [[a componentsJoinedByString:@"."] compare:[b componentsJoinedByString:@"."]];
};

/* What a plan reads: the entity, where the condition holds; the columns,
   sorted. Its definitions first, each a set its condition may use. */
@implementation ORMQueryPlan : CPObject
{
    CPArray          _definitions  @accessors(readonly, getter=definitions);
    CPString         _entityName   @accessors(readonly, getter=entityName);
    ORMPlanCondition _condition    @accessors(readonly, getter=condition);
    CPArray          _columns      @accessors(readonly, getter=columns);
    CPArray          _sorts        @accessors(readonly, getter=sorts);
    /* By columns' values, once the rows are read. */
    CPArray          _rowSorts     @accessors(property=rowSorts);
    CPArray          _notes        @accessors(readonly, getter=notes);
    /* A union: the rows of each, together. */
    CPArray          _variants     @accessors(property=variants);
    /* The columns a variant leaves empty: its row only where no other has
       one. */
    CPIndexSet       _outerColumns @accessors(property=outerColumns);
}

+ (id)planReading:(CPString)entityName where:(ORMPlanCondition)condition columns:(CPArray)columns sorts:(CPArray)sorts
            notes:(CPArray)notes
{
    return [self planReading:entityName where:condition columns:columns sorts:sorts notes:notes definitions:[]];
}

+ (id)planReading:(CPString)entityName where:(ORMPlanCondition)condition columns:(CPArray)columns sorts:(CPArray)sorts
            notes:(CPArray)notes definitions:(CPArray)definitions
{
    var plan = [[self alloc] init];
    plan._definitions = definitions ? [definitions copy] : [];
    plan._entityName = entityName;
    plan._condition = condition;
    plan._columns = columns ? [columns copy] : [];
    plan._sorts = sorts ? [sorts copy] : [];
    plan._notes = notes ? [notes copy] : [];
    return plan;
}

- (id)copy
{
    return self;
}

/* Each column's value as a key path from the object read; nil where one
   is a variable's. */
- (CPArray)listedPaths
{
    var listed = [];

    for (var i = 0; i < [_columns count]; i++)
    {
        var column = _columns[i];

        if ([column value] != nil)
        {
            /* Computed of the object read: listed with it, or not at all;
               of what a variable is bound to, not of the object alone. */
            var paths = [[column value] paths];

            for (var p = 0; p < paths.length; p++)
                if ([paths[p] variable] != nil && [[column value] operands] != nil)
                    return nil;

            continue;
        }

        if ([[column path] variable] != nil)
            return nil;

        var keys = [column trail] || [],
            path = [column identifierKey] != nil ? [keys arrayByAddingObject:[column identifierKey]] : keys;

        if (![listed containsObject:path])
            listed.push(path);
    }

    return listed;
}

/* Whether a path is a function of the rows: listed, or reached from a
   listed object (@[ trail, identifier ]) through to-ones. */
- (BOOL)path:(CPArray)path isByRows:(CPArray)listed identified:(CPArray)identified
{
    if ([listed containsObject:path])
        return YES;

    for (var i = 0; i < identified.length; i++)
        if (ORMHasPrefix(path, identified[i][0]) && [path count] > [identified[i][0] count])
            return YES;

    return NO;
}

/* Whether rows in the order of these key paths come in the order of their
   identities: each part of the order read in the rows, and some prefix of
   it determining every column (or the key, the entity's identifying
   attributes, in it whole). */
- (BOOL)rowsFollowOrder:(CPArray)order key:(CPArray)key
{
    var listed = [self listedPaths];

    if (!([listed count] > 0))
        return NO;

    /* The objects the rows list by their identifiers: [ trail, identifier ]. */
    var identified = [];

    for (var i = 0; i < [_columns count]; i++)
        if ([_columns[i] identifierKey] != nil)
            identified.push([[_columns[i] trail] || [], [_columns[i] identifierKey]]);

    var prefix = [];

    for (var o = 0; o < [order count]; o++)
    {
        var part = order[o];

        /* The rows do not say where they are in the order. */
        if (![self path:part isByRows:listed identified:identified])
            return NO;

        prefix.push(part);

        /* Whether the prefix determines every column: each in it, reached
           from an object it identifies, or the whole key in it. */
        var whole = [key count] > 0;

        for (var k = 0; k < [key count]; k++)
            whole = whole && [prefix containsObject:[key[k]]];

        var determined = YES;

        for (var l = 0; l < listed.length; l++)
        {
            var path = listed[l],
                one = whole || [prefix containsObject:path];

            for (var i = 0; i < identified.length; i++)
            {
                var identifier = [identified[i][0] arrayByAddingObject:identified[i][1]];
                one = one || ([prefix containsObject:identifier] && ORMHasPrefix(path, identified[i][0]));
            }

            determined = determined && one;
        }

        if (determined)
            return YES;
    }

    return NO;
}

/* Whether its sorts order its rows: -rowsFollowOrder:key: of its sorts'
   paths. */
- (BOOL)ordersItsRows
{
    var order = [];

    for (var i = 0; i < [_sorts count]; i++)
        order.push([[_sorts[i] path] keys]);

    return [self rowsFollowOrder:order key:nil];
}

/* Whether the aggregate's bag is of the object read itself: its plan reads
   the same entity, grouped by the object it reads, here the object read (by
   its identifier). Then what the bag reads is read from the object too. */
- (BOOL)bagIsOfTheObjectRead:(ORMPlanValue)value
{
    var bagPlan = [[value bag] plan],
        group = [bagPlan columnOfNode:[value groupColumn] || @""];

    return _entityName != nil && [bagPlan entityName] === _entityName && group != nil && [[group path] variable] == nil
        && !([[[group path] keys] count] > 0) && [[value groupPath] variable] == nil && [[[value groupPath] keys] count] <= 1
        && !([[value alsoColumns] count] > 0) && [value windowColumn] == nil;
}

/* A window's trails from the object read: to its partition, and down to
   the members and what its bag reads of each (a member changed changes the
   window of every object of its partition); and what its bounds and
   equalities read here. nil where its partition is not reached from the
   object read, or its members are not named. */
- (CPArray)trailsOfWindow:(ORMPlanValue)value
{
    var keys = [[value groupPath] keys],
        theirs = [[[value bag] plan] trailsFromRead];

    if ([[value groupPath] variable] != nil || !([keys count] > 0) || [value membersKey] == nil || theirs == nil)
        return nil;

    var partition = [keys subarrayWithRange:CPMakeRange(0, [keys count] - 1)],
        down = [partition arrayByAddingObject:[value membersKey]],
        up = [[[[[value bag] plan] columnOfNode:[value groupColumn] || @""] path] keys] || [],
        trails = [keys, down];

    for (var i = 0; i < [theirs count]; i++)
    {
        var trail = theirs[i];

        /* Back up to the partition from a member: from the partition. */
        if ([up count] > 0 && [trail count] >= [up count] && [[trail subarrayWithRange:CPMakeRange(0, [up count])] isEqualToArray:up])
        {
            var rest = [trail subarrayWithRange:CPMakeRange([up count], [trail count] - [up count])];

            if ([partition count] + [rest count] > 0)
                trails.push([partition arrayByAddingObjectsFromArray:rest]);

            continue;
        }

        trails.push([down arrayByAddingObjectsFromArray:trail]);
    }

    var here = [].concat([value alsoValues] || []);

    here.push([value windowValue]);

    if ([value windowOtherValue] != nil)
        here.push([value windowOtherValue]);

    for (var h = 0; h < here.length; h++)
    {
        var paths = [here[h] paths];

        for (var p = 0; p < paths.length; p++)
        {
            if ([paths[p] variable] != nil)
                return nil;

            if ([[paths[p] keys] count] > 0)
                trails.push([paths[p] keys]);
        }
    }

    return trails;
}

/* The trails of keys from the object read to what the plan reads: the
   relationships it follows and the attributes it compares, sorted; nil
   where it reads what no trail from the object says (a join, a variable
   bound nowhere). A row's object changed along one of them may change
   whether the plan reads it, or what it lists. */
- (CPArray)trailsFromRead
{
    var trails = [CPSet set];

    /* A union: what each variant reads. */
    if ([_variants count] > 0)
    {
        for (var i = 0; i < [_variants count]; i++)
        {
            var theirs = [_variants[i] trailsFromRead];

            if (theirs == nil)
                return nil;

            [trails addObjectsFromArray:theirs];
        }

        return [[trails allObjects] sortedArrayUsingFunction:ORMCompareTrails context:nil];
    }

    /* Aggregates of bags of the object read: what each bag reads. */
    var bagged = [];

    [_condition addBagValuesTo:bagged];

    for (var i = 0; i < [_columns count]; i++)
        if ([_columns[i] value] != nil)
            [[_columns[i] value] addBagValuesTo:bagged];

    var bags = [CPSet set];

    for (var i = 0; i < bagged.length; i++)
    {
        var value = bagged[i],
            theirs = [value windowColumn] != nil ? [self trailsOfWindow:value]
                : [self bagIsOfTheObjectRead:value] ? [[[value bag] plan] trailsFromRead] : nil;

        if (theirs == nil)
            return nil;

        [trails addObjectsFromArray:theirs];
        [bags addObject:[[value bag] name]];
    }

    /* Sets it defines are those bags, or ones they define. */
    for (var i = 0; i < [_definitions count]; i++)
    {
        var name = [_definitions[i] name];

        if (![bags containsObject:name] && ![name hasPrefix:@"bag"])
            return nil;
    }

    if (_condition != nil && ![_condition collectTrailsAllowingBagsInto:trails])
        return nil;

    var bindings = @{};

    [_condition addBindingsWith:@{} to:bindings];

    for (var i = 0; i < [_columns count]; i++)
    {
        var column = _columns[i];

        if ([column value] != nil)
        {
            /* Computed: what it is computed from; a bag's, above. */
            var paths = [[column value] paths];

            for (var p = 0; p < paths.length; p++)
            {
                var trail = [paths[p] trailWith:bindings];

                if (trail == nil)
                    return nil;

                if ([trail count] > 0)
                    [trails addObject:trail];
            }

            continue;
        }

        var trail = [self trailOfColumn:column];

        if (trail == nil)
            return nil;

        if ([trail count] > 0)
            [trails addObject:trail];
    }

    return [[trails allObjects] sortedArrayUsingFunction:ORMCompareTrails context:nil];
}

/* The column for a node, by its id; nil for none. */
- (ORMPlanColumn)columnOfNode:(CPString)nodeId
{
    for (var i = 0; i < [_columns count]; i++)
        if (nodeId != nil && [_columns[i] nodeId] === nodeId)
            return _columns[i];

    return nil;
}

/* A column's trail from the object read, through the variables the
   condition binds; nil for a computed column, or one not reached. */
- (CPArray)trailOfColumn:(ORMPlanColumn)column
{
    if ([column value] != nil || [column path] == nil)
        return nil;

    var bound = @{};

    [_condition addBindingsWith:@{} to:bound];

    return [[column path] trailWith:bound];
}

/* Whether a column is the object read itself (each variant's, in a
   union). */
- (BOOL)listsTheObjectRead
{
    if ([_variants count] > 0)
    {
        for (var i = 0; i < [_variants count]; i++)
            if (![_variants[i] listsTheObjectRead])
                return NO;

        return YES;
    }

    for (var i = 0; i < [_columns count]; i++)
    {
        var column = _columns[i];

        if ([column value] == nil && [[column path] variable] == nil && !([[[column path] keys] count] > 0))
            return YES;
    }

    return NO;
}

/* The plan as text: "read Employee", "where ...", "list ...", "order by
   ...", its definitions first. */
- (CPString)text
{
    if (_entityName == nil)
        return @"read nothing";

    if ([_variants count] > 0)
    {
        var each = [];

        for (var i = 0; i < [_variants count]; i++)
            each.push([_variants[i] text]);

        var together = @"the rows of each, together:\n" + [each componentsJoinedByString:@"\nand\n"];

        if ([_outerColumns count] > 0)
        {
            var titles = [];

            for (var index = [_outerColumns firstIndex]; index !== CPNotFound; index = [_outerColumns indexGreaterThanIndex:index])
                titles.push(ORMPlanSaid([_columns[index] title]));

            together += @"\na row with no " + [titles componentsJoinedByString:@", "] + @" only where no other has some";
        }

        return together;
    }

    var lines = ORMPlanDescriptions(_definitions);

    lines.push(@"read " + _entityName);

    if (_condition != nil)
        lines.push(@"where " + [_condition description]);

    if ([_columns count] > 0)
        lines.push(@"list " + [ORMPlanDescriptions(_columns) componentsJoinedByString:@", "]);

    if ([_sorts count] > 0)
        lines.push(@"order by " + [ORMPlanDescriptions(_sorts) componentsJoinedByString:@", "]);

    if ([_rowSorts count] > 0)
    {
        /* By each column, its title. */
        var by = [],
            columns = [self rowSortColumns];

        for (var i = 0; i < columns.length; i++)
            by.push(ORMPlanSaid([_columns[columns[i][0]] title]) + @" " + (columns[i][1] ? @"ascending" : @"descending"));

        lines.push(@"rows sorted by " + [by componentsJoinedByString:@", "]);
    }

    return [lines componentsJoinedByString:@"\n"];
}

/* The row sorts as [ column index, ascending ]: those of columns it
   lists. */
- (CPArray)rowSortColumns
{
    var columns = [];

    for (var s = 0; s < [_rowSorts count]; s++)
    {
        var sort = _rowSorts[s];

        for (var i = 0; i < [_columns count]; i++)
        {
            if ([_columns[i] nodeId] === ([sort nodeId] || @""))
            {
                columns.push([i, [sort ascending]]);
                break;
            }
        }
    }

    return columns;
}

- (CPString)description
{
    return [self text];
}

#pragma mark Property lists

/* The plan as a property list, as -[ORMQueryPlan propertyList] writes it. */
- (id)propertyList
{
    var list = @{};

    if ([_definitions count] > 0)
    {
        var definitions = [];

        for (var i = 0; i < [_definitions count]; i++)
            definitions.push(@{ @"name": [_definitions[i] name], @"plan": [[_definitions[i] plan] propertyList] });

        [list setObject:definitions forKey:@"definitions"];
    }

    if (_entityName != nil)
        [list setObject:_entityName forKey:@"entity"];

    if (_condition != nil)
        [list setObject:[_condition listed] forKey:@"condition"];

    var columns = [];

    for (var i = 0; i < [_columns count]; i++)
    {
        var column = _columns[i];

        if ([column value] != nil)
        {
            columns.push(@{ @"title": [column title] || @"", @"node": [column nodeId] || @"", @"value": [[column value] listed] });
            continue;
        }

        var item = @{};

        [item setObject:[column title] || @"" forKey:@"title"];
        [item setObject:[column nodeId] || @"" forKey:@"node"];
        [item setObject:[[column path] listed] || @{ @"steps": [] } forKey:@"path"];

        if ([column trail] != nil)
            [item setObject:[column trail] forKey:@"trail"];

        if ([column identifierKey] != nil)
            [item setObject:[column identifierKey] forKey:@"identifier"];

        if ([[column identifierParts] count] > 0)
            [item setObject:[column identifierParts] forKey:@"identifierParts"];

        columns.push(item);
    }

    [list setObject:columns forKey:@"columns"];

    var sorts = [];

    for (var i = 0; i < [_sorts count]; i++)
        sorts.push(@{ @"path": [[_sorts[i] path] listed], @"ascending": [_sorts[i] ascending] });

    [list setObject:sorts forKey:@"sorts"];

    if ([_rowSorts count] > 0)
    {
        var rowSorts = [];

        for (var i = 0; i < [_rowSorts count]; i++)
            rowSorts.push(@{ @"column": [_rowSorts[i] nodeId] || @"", @"ascending": [_rowSorts[i] ascending] });

        [list setObject:rowSorts forKey:@"rowSorts"];
    }

    [list setObject:_notes forKey:@"notes"];

    if ([_variants count] > 0)
    {
        var variants = [];

        for (var i = 0; i < [_variants count]; i++)
            variants.push([_variants[i] propertyList]);

        [list setObject:variants forKey:@"variants"];
    }

    if ([_outerColumns count] > 0)
    {
        var outer = [];

        for (var index = [_outerColumns firstIndex]; index !== CPNotFound; index = [_outerColumns indexGreaterThanIndex:index])
            outer.push(index);

        [list setObject:outer forKey:@"outerColumns"];
    }

    return list;
}

/* The names of its parameters, sorted. */
- (CPArray)parameterNames
{
    var found = { names: [CPSet set], values: nil, missing: nil };

    ORMPlanReplaceParameters([self propertyList], found);

    return [[found.names allObjects] sortedArrayUsingSelector:@selector(compare:)];
}

/* The same plan, each parameter's value (text, as a constant's) put in its
   place; nil, and the error, where one has none. */
- (ORMQueryPlan)planBinding:(CPDictionary)values error:(/* @ref */ id)error
{
    var found = { names: [CPSet set], values: values || @{}, missing: nil },
        bound = ORMPlanReplaceParameters([self propertyList], found);

    if (found.missing != nil)
    {
        if (error)
            @deref(error) = [CPError errorWithDomain:ORMQueryPlanErrorDomain code:4
                userInfo:@{ CPLocalizedDescriptionKey: @"No value for the plan's parameter " + found.missing + @"." }];

        return nil;
    }

    return [ORMQueryPlan planWithPropertyList:bound error:error];
}

/* A plan read back from its property list; nil, and the error, where it
   is not one. */
+ (id)planWithPropertyList:(id)list error:(/* @ref */ id)error
{
    var failure = { error: nil },
        plan = ORMReadPlan(list, @{}, failure);

    if (plan == nil && error)
        @deref(error) = failure.error || ORMPlanError(@"it could not be read.");

    return plan;
}

@end

#pragma mark Computing

/* A number as Objective-C's NSNumber says a double: C's %0.16g, sixteen
   digits at most, trailing zeros dropped, an exponent (of two digits at
   least) below 1e-4 and from 1e16 up. A whole number JavaScript holds
   exactly, as its digits (an integer's %lld). */
function ORMPlanNumberText(/* number */ number)
{
    if (!isFinite(number))
        return number !== number ? @"nan" : number > 0 ? @"inf" : @"-inf";

    if (Number.isSafeInteger(number))
        return String(number);

    var exponential = number.toExponential(15),
        exponent = Number(exponential.substring(exponential.indexOf("e") + 1));

    if (exponent < -4 || exponent >= 16)
    {
        var mantissa = exponential.substring(0, exponential.indexOf("e")).replace(/\.?0+$/, ""),
            magnitude = String(Math.abs(exponent));

        return mantissa + "e" + (exponent < 0 ? "-" : "+") + (magnitude.length < 2 ? "0" + magnitude : magnitude);
    }

    return number.toFixed(15 - exponent).replace(/\.?0+$/, "");
}

/* Whether a value is a number: an NSNumber, a decimal or a flag included. */
function ORMPlanIsNumeric(/* id */ value)
{
    return ORMPlanIsNumber(value) || (value != nil && value.isa != nil && [value isKindOfClass:[CPDecimalNumber class]]);
}

/* Whether a number is held whole: not a decimal, not a float or double.
   CAPPUCCINO: JavaScript has one kind of number; one with no fraction is
   whole, as the same value is in Objective-C but for one written 2.0. */
var ORMPlanIsWhole = function(number)
{
    return typeof number === "boolean" || (typeof number === "number" && Number.isInteger(number));
};

/* A number's double. */
var ORMPlanDoubleOf = function(number)
{
    return typeof number === "object" ? [number doubleValue] : Number(number);
};

/* A number as a decimal: as -[NSNumber decimalValue] makes one of a
   double, of its sixteen significant digits. */
function ORMPlanDecimalOf(/* id */ number)
{
    if (typeof number === "object")
        return number;

    return [CPDecimalNumber decimalNumberWithString:ORMPlanNumberText(Number(number))];
}

/* One decimal less another.
   CAPPUCCINO: Cappuccino's CPDecimalSubtract() makes 0 - 0 a negative
   zero, ordered below 0 (the fork's fix/decimal-subtract-zero); until
   the fork's pin has it, x - 0 is x here. */
function ORMPlanDecimalDifference(/* CPDecimalNumber */ left, /* CPDecimalNumber */ right)
{
    return CPDecimalIsZero([right decimalValue]) ? left : [left decimalNumberBySubtracting:right];
}

/* A value's kind, for comparing: 0 a number, 1 a string, 2 a date, 3
   another. */
function ORMPlanCompareRank(/* id */ value)
{
    if (ORMPlanIsNumeric(value))
        return 0;

    if (ORMPlanIsString(value))
        return 1;

    return value instanceof Date ? 2 : 3;
}

/* The order of two values of a kind: numbers (a decimal with either),
   strings, dates; -compare:'s answer.
   CAPPUCCINO: values of different kinds, which Objective-C's -compare:
   does not take, are in the order numbers, strings, dates, others. */
function ORMPlanOrder(/* id */ left, /* id */ right)
{
    var leftRank = ORMPlanCompareRank(left),
        rightRank = ORMPlanCompareRank(right);

    if (leftRank !== rightRank)
        return leftRank < rightRank ? CPOrderedAscending : CPOrderedDescending;

    if (leftRank === 0 && (typeof left === "object" || typeof right === "object"))
        return CPDecimalCompare([ORMPlanDecimalOf(left) decimalValue], [ORMPlanDecimalOf(right) decimalValue]);

    if (leftRank === 3)
        return [left compare:right];

    var a = leftRank === 0 ? Number(left) : leftRank === 2 ? left.getTime() : left,
        b = rightRank === 0 ? Number(right) : rightRank === 2 ? right.getTime() : right;

    return a < b ? CPOrderedAscending : a > b ? CPOrderedDescending : CPOrderedSame;
}

/* Two numbers' sum, difference, product or quotient (the function's), in
   the kind both are: nil for a division by zero. */
var ORMArithmetic = function(aFunction, a, b)
{
    var divide = aFunction === @"divide";

    if (divide && ORMPlanDoubleOf(b) === 0)
        return nil;

    if (typeof a === "object" || typeof b === "object")
    {
        var left = ORMPlanDecimalOf(a),
            right = ORMPlanDecimalOf(b);

        try
        {
            if (aFunction === @"add")
                return [left decimalNumberByAdding:right];

            if (aFunction === @"subtract")
                return ORMPlanDecimalDifference(left, right);

            if (aFunction === @"multiply")
                return [left decimalNumberByMultiplyingBy:right];

            return [left decimalNumberByDividingBy:right];
        }
        catch (exception)
        {
            return nil;
        }
    }

    var x = Number(a),
        y = Number(b);

    return aFunction === @"add" ? x + y : aFunction === @"subtract" ? x - y : aFunction === @"multiply" ? x * y : x / y;
};

/* The number rounded to the places, by the mode (CPRoundPlain: half away
   from zero). */
var ORMRounded = function(number, places, mode)
{
    if (ORMPlanIsWhole(number) && places >= 0)
        return number;

    var handler = [CPDecimalNumberHandler decimalNumberHandlerWithRoundingMode:mode scale:places raiseOnExactness:NO
                                                              raiseOnOverflow:NO raiseOnUnderflow:NO raiseOnDivideByZero:NO],
        rounded = [ORMPlanDecimalOf(number) decimalNumberByRoundingAccordingToBehavior:handler];

    return typeof number === "object" ? rounded : [rounded doubleValue];
};

/* Dates are computed in Foundation's (ICU's) Gregorian calendar in UTC,
   as the sample populations' moments are: Julian before its first day,
   15 October 1582 (this moment). */
var ORMPlanCutover = -12219292800000;

/* The days from 1970-01-01 to a day of the Julian calendar; nil for no
   such day (the 29th of February of a year not divisible by four). ICU
   reads the days 5 to 14 October 1582, which no one lived, as Julian too. */
function ORMPlanJulianDays(/* int */ year, /* int */ month, /* int */ day)
{
    var lengths = [31, year % 4 === 0 ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];

    if (month < 1 || month > 12 || day < 1 || day > lengths[month - 1])
        return nil;

    var a = Math.floor((14 - month) / 12),
        y = year + 4800 - a,
        m = month + 12 * a - 3;

    return day + Math.floor((153 * m + 2) / 5) + 365 * y + Math.floor(y / 4) - 32083 - 2440588;
}

/* Whether a day is before the calendar's first Gregorian one. */
var ORMPlanIsJulian = function(year, month, day)
{
    return year < 1582 || (year === 1582 && (month < 10 || (month === 10 && day < 15)));
};

/* The milliseconds from 1970 to the start of a day; nil for a day the
   calendar has not (the 30th of February). */
var ORMPlanStartOf = function(year, month, day)
{
    if (ORMPlanIsJulian(year, month, day))
    {
        var days = ORMPlanJulianDays(year, month, day);

        return days == nil ? nil : days * 86400000;
    }

    var moment = new Date(0);

    moment.setUTCFullYear(year, month - 1, day);

    if (moment.getUTCFullYear() !== year || moment.getUTCMonth() !== month - 1 || moment.getUTCDate() !== day)
        return nil;

    return moment.getTime();
};

/* The day a moment (in milliseconds) is on: [year, month, day, the
   milliseconds since it started]. */
var ORMPlanDayOf = function(time)
{
    var days = Math.floor(time / 86400000),
        since = time - days * 86400000;

    if (time >= ORMPlanCutover)
    {
        var date = new Date(days * 86400000);

        return [date.getUTCFullYear(), date.getUTCMonth() + 1, date.getUTCDate(), since];
    }

    var c = days + 2440588 + 32082,
        d = Math.floor((4 * c + 3) / 1461),
        e = c - Math.floor(1461 * d / 4),
        m = Math.floor((5 * e + 2) / 153);

    return [d - 4800 + Math.floor(m / 10), m + 3 - 12 * Math.floor(m / 10), e - Math.floor((153 * m + 2) / 5) + 1, since];
};

/* How many days a month has. */
var ORMPlanMonthLength = function(year, month)
{
    var leap = ORMPlanIsJulian(year, month, 1) ? year % 4 === 0 : (year % 4 === 0 && year % 100 !== 0) || year % 400 === 0;

    return [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1];
};

/* A moment so many months on (or back), on the same day or the month's
   last, at the same time: NSCalendar's adding of months. */
var ORMPlanAddMonths = function(time, months)
{
    var day = ORMPlanDayOf(time),
        index = day[0] * 12 + (day[1] - 1) + months,
        year = Math.floor(index / 12),
        month = index - year * 12 + 1;

    return ORMPlanStartOf(year, month, MIN(day[2], ORMPlanMonthLength(year, month))) + day[3];
};

/* The whole months from one moment to another: NSCalendar's difference
   in months, how many can be added to the first not to pass the second. */
var ORMPlanMonthsBetween = function(first, last)
{
    var from = ORMPlanDayOf(first),
        to = ORMPlanDayOf(last),
        months = (to[0] - from[0]) * 12 + (to[1] - from[1]);

    if (last >= first)
    {
        while (months > 0 && ORMPlanAddMonths(first, months) > last)
            months--;
    }
    else
    {
        while (months < 0 && ORMPlanAddMonths(first, months) < last)
            months++;
    }

    return months;
};

/* The forms ISO 8601 text of a moment is read in, as ORMKit's formatters
   read them: yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX, yyyy-MM-dd'T'HH:mm:ssXXXXX,
   yyyy-MM-dd'T'HH:mm:ss.SSS, yyyy-MM-dd'T'HH:mm:ss, yyyy-MM-dd HH:mm:ss
   and yyyy-MM-dd. The groups: year, month, day, hours, minutes, seconds,
   fraction, zone. */
var ORMPlanMomentPatterns = [
    /^(\d{1,4})-(\d{1,2})-(\d{1,2})T(\d{1,2}):(\d{1,2}):(\d{1,2})\.(\d+)(Z|[+-]\d{2}(?::?\d{2})?)$/,
    /^(\d{1,4})-(\d{1,2})-(\d{1,2})T(\d{1,2}):(\d{1,2}):(\d{1,2})()(Z|[+-]\d{2}(?::?\d{2})?)$/,
    /^(\d{1,4})-(\d{1,2})-(\d{1,2})T(\d{1,2}):(\d{1,2}):(\d{1,2})\.(\d+)()$/,
    /^(\d{1,4})-(\d{1,2})-(\d{1,2})T(\d{1,2}):(\d{1,2}):(\d{1,2})()()$/,
    /^(\d{1,4})-(\d{1,2})-(\d{1,2}) (\d{1,2}):(\d{1,2}):(\d{1,2})()()$/,
    /^(\d{1,4})-(\d{1,2})-(\d{1,2})()()()()()$/
];

/* The date a text says in one of the patterns (each of the groups above),
   in UTC where it says no zone. As ICU reads them, a field may have fewer
   digits ("2026-1-5", "8:5:3", a year "26"), a fraction any number, and a
   zone is "Z", "+02", "+0200" or "+02:00". Nil where the text says none,
   or a day or time no calendar has (the 30th of February, hour 24). */
function ORMPlanDateOf(/* CPString */ text, /* CPArray */ patterns)
{
    for (var i = 0; i < patterns.length; i++)
    {
        var parts = patterns[i].exec(text);

        if (parts == nil)
            continue;

        var hours = Number(parts[4] || 0),
            minutes = Number(parts[5] || 0),
            seconds = Number(parts[6] || 0),
            milliseconds = parts[7] ? Math.round(Number("0." + parts[7]) * 1000) : 0,
            start = ORMPlanStartOf(Number(parts[1]), Number(parts[2]), Number(parts[3]));

        if (start == nil || hours > 23 || minutes > 59 || seconds > 59)
            return nil;

        var time = start + ((hours * 60 + minutes) * 60 + seconds) * 1000 + milliseconds,
            zone = parts[8];

        if (zone && zone !== "Z")
        {
            var digits = zone.substring(1).replace(":", ""),
                offset = (Number(digits.substring(0, 2)) * 60 + Number(digits.substring(2, 4) || 0)) * (zone.charAt(0) === "-" ? -1 : 1);

            time -= offset * 60000;
        }

        return new Date(time);
    }

    return nil;
}

/* A moment: a date, or ISO 8601 text as a service answers with one; nil
   for anything else. */
var ORMPlanMomentOf = function(value)
{
    if (value instanceof Date)
        return value;

    return ORMPlanIsString(value) ? ORMPlanDateOf(value, ORMPlanMomentPatterns) : nil;
};

/* The formatters of the zones asked for, by name; false for a name no
   zone has. */
var ORMPlanZones = {};

/* How far ahead of UTC (in milliseconds) the zone named is at a moment; 0
   for a zone of no name, or of a name no zone has, which is UTC. */
var ORMPlanZoneOffset = function(time, zone)
{
    if (!ORMPlanIsString(zone) || !/^[A-Za-z][A-Za-z0-9_+\-\/]*$/.test(zone))
        return 0;

    if (!ORMPlanZones.hasOwnProperty(zone))
    {
        try
        {
            ORMPlanZones[zone] = new Intl.DateTimeFormat("en-US", { timeZone: zone, hourCycle: "h23", era: "short", year: "numeric",
                month: "numeric", day: "numeric", hour: "numeric", minute: "numeric", second: "numeric" });
        }
        catch (exception)
        {
            ORMPlanZones[zone] = false;
        }
    }

    var formatter = ORMPlanZones[zone];

    if (!formatter)
        return 0;

    var parts = formatter.formatToParts(new Date(time)),
        fields = {};

    for (var i = 0; i < parts.length; i++)
        fields[parts[i].type] = parts[i].value;

    var year = Number(fields.year),
        there = new Date(0),
        whole = Math.floor(time / 1000) * 1000;

    /* Intl's calendar is proleptic Gregorian, as Date's is. */
    there.setUTCFullYear(fields.era === "BC" ? 1 - year : year, Number(fields.month) - 1, Number(fields.day));
    there.setUTCHours(Number(fields.hour), Number(fields.minute), Number(fields.second), 0);

    return there.getTime() - whole;
};

/* The day (or the month's first day) a moment is on in the zone named, as
   a date: midnight UTC of that day, as every date is. */
var ORMPlanDayIn = function(moment, zone, wholeMonth)
{
    var time = moment.getTime(),
        day = ORMPlanDayOf(time + ORMPlanZoneOffset(time, zone));

    return new Date(ORMPlanStartOf(day[0], day[1], wholeMonth ? 1 : day[2]));
};

/* The functions of dates. */
var ORMPlanDateFunctions = [@"date", @"days", @"months", @"minutes", @"addDays", @"addMonths", @"month", @"today", @"dateIn", @"monthIn",
    @"todayIn"];

/* A date function's value (ORMKit's docs/EXPRESSIONS.md), in UTC or in the
   zone given; nil where an argument is not of its kind. */
var ORMDateFunction = function(aFunction, given)
{
    if (aFunction === @"today")
        return ORMPlanDayIn(new Date(), nil, NO);

    if (aFunction === @"todayIn")
        return ORMPlanDayIn(new Date(), given[0], NO);

    var first = ORMPlanMomentOf(given[0]);

    if (first == nil)
        return nil;

    if (aFunction === @"date" || aFunction === @"month")
        return ORMPlanDayIn(first, nil, aFunction === @"month");

    if (aFunction === @"dateIn" || aFunction === @"monthIn")
        return ORMPlanDayIn(first, given.length > 1 ? given[1] : nil, aFunction === @"monthIn");

    var second = given.length > 1 ? given[1] : nil;

    if (aFunction === @"addDays" || aFunction === @"addMonths")
    {
        if (!ORMPlanIsNumeric(second))
            return nil;

        var by = Math.trunc(ORMPlanDoubleOf(second));

        return new Date(aFunction === @"addDays" ? first.getTime() + by * 86400000 : ORMPlanAddMonths(first.getTime(), by));
    }

    var last = ORMPlanMomentOf(second);

    if (last == nil)
        return nil;

    if (aFunction === @"minutes")
        return Math.trunc((last.getTime() - first.getTime()) / 60000);

    if (aFunction === @"days")
        return Math.round((ORMPlanDayIn(last, nil, NO).getTime() - ORMPlanDayIn(first, nil, NO).getTime()) / 86400000);

    return ORMPlanMonthsBetween(first.getTime(), last.getTime());
};

/* The value of a function (a value's "function") of the values; nil where
   one is not of the kind it takes. */
function ORMPlanApply(/* CPString */ aFunction, /* CPArray */ values)
{
    var given = [];

    for (var i = 0; i < [values count]; i++)
        given.push(values[i] != nil ? values[i] : [CPNull null]);

    var first = given.length > 0 ? given[0] : [CPNull null],
        second = given.length > 1 ? given[1] : [CPNull null];

    if (aFunction === @"coalesce")
    {
        var chosen = first !== [CPNull null] ? first : second;

        return chosen !== [CPNull null] ? chosen : nil;
    }

    if (aFunction === @"min" || aFunction === @"max")
    {
        var kind = ORMPlanCompareRank(first);

        if (kind === 3 || kind !== ORMPlanCompareRank(second))
            return nil;

        var order = ORMPlanOrder(first, second);

        return (order === CPOrderedDescending) === (aFunction === @"min") ? second : first;
    }

    if (ORMPlanDateFunctions.indexOf(aFunction) !== -1)
        return ORMDateFunction(aFunction, given);

    for (var i = 0; i < given.length; i++)
        if (!ORMPlanIsNumeric(given[i]))
            return nil;

    if (aFunction === @"negate" && given.length === 1)
        return ORMArithmetic(@"subtract", 0, first);

    if (aFunction === @"abs" && given.length === 1)
        return ORMPlanDoubleOf(first) < 0 ? ORMArithmetic(@"subtract", 0, first) : first;

    if (aFunction === @"round" && given.length === 2)
        return ORMRounded(first, Math.trunc(ORMPlanDoubleOf(second)), CPRoundPlain);

    /* Whole: down (how many batches some stock makes), or up (how many
       batches make so many). */
    if (aFunction === @"floor" && given.length === 1)
        return ORMRounded(first, 0, CPRoundDown);

    if (aFunction === @"ceil" && given.length === 1)
        return ORMRounded(first, 0, CPRoundUp);

    if (given.length === 2 && [@"add", @"subtract", @"multiply", @"divide"].indexOf(aFunction) !== -1)
        return ORMArithmetic(aFunction, first, second);

    return nil;
}

#pragma mark Reading back

/* Reading back: each part checked, the first wrong one the error. A
   failure is { error }, the error put in it. */

/* The functions a value applies, and how many operands each takes. */
var ORMPlanFunctionArities = function()
{
    return { add: 2, subtract: 2, multiply: 2, divide: 2, negate: 1, round: 2, floor: 1, ceil: 1, abs: 1,
             min: 2, max: 2, coalesce: 2, date: 1, days: 2, months: 2, minutes: 2,
             addDays: 2, addMonths: 2, month: 1, today: 0, dateIn: 2, monthIn: 2, todayIn: 1 };
};

var ORMPlanError = function(text)
{
    return [CPError errorWithDomain:ORMQueryPlanErrorDomain code:1
                           userInfo:@{ CPLocalizedDescriptionKey: @"Not a query plan: " + text }];
};

var ORMReadPath = function(list, failure)
{
    if (!ORMPlanIsDictionary(list) || !ORMPlanIsArray([list objectForKey:@"steps"]))
    {
        failure.error = ORMPlanError(@"a path is a dictionary with steps.");
        return nil;
    }

    var variable = [list objectForKey:@"variable"];

    if (variable != nil && !ORMPlanIsName(variable))
    {
        failure.error = ORMPlanError(ORMPlanSaid(variable) + @" is no variable's name.");
        return nil;
    }

    var steps = [],
        listed = [list objectForKey:@"steps"];

    for (var i = 0; i < listed.length; i++)
    {
        var step = listed[i],
            key = ORMPlanIsDictionary(step) ? [step objectForKey:@"key"] : nil,
            as = ORMPlanIsDictionary(step) ? [step objectForKey:@"as"] : nil;

        if (ORMPlanIsName(key))
            steps.push([ORMPlanStep stepWithKey:key]);
        else if (ORMPlanIsName(as))
            steps.push([ORMPlanStep stepAsEntity:as]);
        else
        {
            failure.error = ORMPlanError(ORMPlanSaid(key != nil ? key : as != nil ? as : step) + @" is no property's or entity's name.");
            return nil;
        }
    }

    return [ORMPlanPath pathFrom:variable steps:steps];
};

var ORMReadValue = function(list, failure)
{
    if (!ORMPlanIsDictionary(list))
    {
        failure.error = ORMPlanError(@"a value is a dictionary.");
        return nil;
    }

    if ([list objectForKey:@"path"] != nil)
    {
        var path = ORMReadPath([list objectForKey:@"path"], failure);
        return path != nil ? [ORMPlanValue valueAtPath:path] : nil;
    }

    var parameter = [list objectForKey:@"parameter"];

    if (parameter != nil)
    {
        if (!ORMPlanIsString(parameter) || !ORMPlanIsString([list objectForKey:@"type"]))
        {
            failure.error = ORMPlanError(@"a parameter has its name and its type.");
            return nil;
        }

        return [ORMPlanValue parameter:parameter type:[list objectForKey:@"type"]];
    }

    var text = [list objectForKey:@"constant"],
        type = [list objectForKey:@"type"];

    if (!ORMPlanIsString(text) || !ORMPlanIsString(type))
    {
        failure.error = ORMPlanError(@"a constant has its text and its type.");
        return nil;
    }

    return [ORMPlanValue constant:text type:type];
};

/* The values of a list, each read; nil at the first that is not one. */
var ORMReadValuesIn = function(list, defined, failure)
{
    var values = [];

    for (var i = 0; i < list.length; i++)
    {
        var value = ORMReadValueIn(list[i], defined, failure);

        if (value == nil)
            return nil;

        values.push(value);
    }

    return values;
};

var ORMPlanWindowComparisons = [@"<", @"<=", @">", @">="];

/* A value that may be an aggregate, its bag reading the sets defined. */
var ORMReadValueIn = function(list, defined, failure)
{
    if (ORMPlanIsDictionary(list) && [list objectForKey:@"apply"] != nil)
    {
        var func = [list objectForKey:@"apply"],
            to = [list objectForKey:@"to"],
            arities = ORMPlanFunctionArities(),
            arity = ORMPlanIsString(func) && arities.hasOwnProperty(func) ? arities[func] : nil;

        if (arity == nil || !ORMPlanIsArray(to) || to.length !== arity)
        {
            failure.error = ORMPlanError(ORMPlanSaid(func) + @" is no function of " + (ORMPlanIsArray(to) ? to.length : 0) + @" values.");
            return nil;
        }

        var operands = ORMReadValuesIn(to, defined, failure);

        return operands != nil ? [ORMPlanValue apply:func to:operands] : nil;
    }

    if (ORMPlanIsDictionary(list) && [list objectForKey:@"aggregate"] != nil)
    {
        var func = [list objectForKey:@"aggregate"];

        /* As the interpreter reads them: also the one value, and how many
           values there are. */
        if (!ORMPlanIn([@"value", @"distinct", @"count", @"sum", @"average", @"max", @"min"], func))
        {
            failure.error = ORMPlanError(ORMPlanSaid(func) + @" is no aggregate function.");
            return nil;
        }

        var name = [list objectForKey:@"in"],
            bag = ORMPlanIsString(name) ? [defined objectForKey:name] : nil;

        if (bag == nil)
        {
            failure.error = ORMPlanError(ORMPlanSaid(name) + @" is no bag defined before it is used.");
            return nil;
        }

        var of = [list objectForKey:@"of"],
            where = [list objectForKey:@"where"],
            is = ORMReadPath([list objectForKey:@"is"], failure);

        if (is == nil || (of != nil && !ORMPlanIsString(of)) || !ORMPlanIsString(where))
        {
            if (failure.error == nil)
                failure.error = ORMPlanError(@"an aggregate names its bag's columns.");

            return nil;
        }

        var alsoWhere = [list objectForKey:@"alsoWhere"] || [],
            alsoAre = [list objectForKey:@"alsoAre"] || [];

        if (!ORMPlanIsArray(alsoWhere) || !ORMPlanIsArray(alsoAre) || alsoWhere.length !== alsoAre.length)
        {
            failure.error = ORMPlanError(@"an aggregate's other groups are columns and their values, as many of each.");
            return nil;
        }

        var values = ORMReadValuesIn(alsoAre, defined, failure);

        if (values == nil)
            return nil;

        var window = [list objectForKey:@"window"];

        if (window != nil)
        {
            var comparison = [list objectForKey:@"windowIs"];

            if (!ORMPlanIsString(window) || !ORMPlanIn(ORMPlanWindowComparisons, comparison))
            {
                failure.error = ORMPlanError(@"an aggregate's window is a column, compared (<, <=, >, >=) with a value.");
                return nil;
            }

            var than = ORMReadValueIn([list objectForKey:@"than"], defined, failure);

            if (than == nil)
                return nil;

            var windowed = [ORMPlanValue aggregate:func of:of in:bag where:where is:is window:window comparison:comparison than:than];

            if ([values count] > 0)
                windowed = [windowed valueAlso:alsoWhere are:values];

            var members = [list objectForKey:@"members"];

            if (members != nil && !ORMPlanIsString(members))
            {
                failure.error = ORMPlanError(@"a window's members are a key.");
                return nil;
            }

            if (members != nil)
                windowed = [windowed valueOfMembers:members];

            var other = [list objectForKey:@"windowAlsoIs"];

            if (other == nil)
                return windowed;

            if (!ORMPlanIn(ORMPlanWindowComparisons, other))
            {
                failure.error = ORMPlanError(@"an aggregate's window's other bound is compared with <, <=, > or >=.");
                return nil;
            }

            var otherThan = ORMReadValueIn([list objectForKey:@"alsoThan"], defined, failure);

            return otherThan != nil ? [windowed valueBoundedAlso:other than:otherThan] : nil;
        }

        return [ORMPlanValue aggregate:func of:of in:bag where:where is:is also:alsoWhere are:values];
    }

    return ORMReadValue(list, failure);
};

var ORMReadCondition = function(list, defined, failure)
{
    if (!ORMPlanIsDictionary(list))
    {
        failure.error = ORMPlanError(@"a condition is a dictionary.");
        return nil;
    }

    var kindName = [list objectForKey:@"kind"],
        kind = ORMPlanIsString(kindName) ? ORMPlanKindNames().indexOf(kindName) : -1;

    if (kind === -1)
    {
        failure.error = ORMPlanError(ORMPlanSaid(kindName) + @" is no kind of condition.");
        return nil;
    }

    var condition = [ORMPlanCondition ofKind:kind];

    if ([list objectForKey:@"operands"] != nil)
    {
        var listed = [list objectForKey:@"operands"],
            operands = [];

        for (var i = 0; i < [listed count]; i++)
        {
            var operand = ORMReadCondition(listed[i], defined, failure);

            if (operand == nil)
                return nil;

            operands.push(operand);
        }

        [condition setOperands:operands];
    }

    if ([list objectForKey:@"operand"] != nil)
    {
        [condition setOperand:ORMReadCondition([list objectForKey:@"operand"], defined, failure)];

        if ([condition operand] == nil)
            return nil;
    }

    if ([list objectForKey:@"left"] != nil)
    {
        var left = ORMReadValueIn([list objectForKey:@"left"], defined, failure);

        if (left == nil)
            return nil;

        [condition setLeft:left];
    }

    if ([list objectForKey:@"right"] != nil)
    {
        var right = ORMReadValueIn([list objectForKey:@"right"], defined, failure);

        if (right == nil)
            return nil;

        [condition setRight:right];
    }

    if ([list objectForKey:@"path"] != nil)
    {
        var path = ORMReadPath([list objectForKey:@"path"], failure);

        if (path == nil)
            return nil;

        [condition setPath:path];
    }

    if ([list objectForKey:@"otherPath"] != nil)
    {
        var otherPath = ORMReadPath([list objectForKey:@"otherPath"], failure);

        if (otherPath == nil)
            return nil;

        [condition setOtherPath:otherPath];
    }

    if ([list objectForKey:@"valuePath"] != nil)
    {
        var valuePath = ORMReadPath([list objectForKey:@"valuePath"], failure);

        if (valuePath == nil)
            return nil;

        [condition setValuePath:valuePath];
    }

    if ([list objectForKey:@"constant"] != nil)
    {
        var constant = ORMReadValue([list objectForKey:@"constant"], failure);

        if (constant == nil)
            return nil;

        [condition setConstant:constant];
    }

    var comparison = [list objectForKey:@"comparison"];

    if (comparison != nil && !ORMPlanIn(ORMPlanComparisons(), comparison))
    {
        failure.error = ORMPlanError(ORMPlanSaid(comparison) + @" is no comparison.");
        return nil;
    }

    [condition setComparison:comparison];

    var func = [list objectForKey:@"function"];

    if (func != nil && !ORMPlanIn(ORMPlanFunctions(), func))
    {
        failure.error = ORMPlanError(ORMPlanSaid(func) + @" is no aggregate function.");
        return nil;
    }

    [condition setFunction:func];

    var variable = [list objectForKey:@"variable"];

    if (variable != nil && !ORMPlanIsName(variable))
    {
        failure.error = ORMPlanError(ORMPlanSaid(variable) + @" is no variable's name.");
        return nil;
    }

    [condition setVariable:variable];

    var number = [list objectForKey:@"number"];

    [condition setNumber:typeof number === "number" && number > 0 ? Math.floor(number) : 0];

    var entity = [list objectForKey:@"entity"];

    if (entity != nil && !ORMPlanIsName(entity))
    {
        failure.error = ORMPlanError(ORMPlanSaid(entity) + @" is no entity's name.");
        return nil;
    }

    [condition setEntityName:entity];

    var trail = [list objectForKey:@"trail"];

    if (trail != nil)
    {
        var keys = ORMPlanIsArray(trail) ? trail : [@""];

        for (var i = 0; i < keys.length; i++)
        {
            if (!ORMPlanIsName(keys[i]))
            {
                failure.error = ORMPlanError(ORMPlanSaid(keys[i]) + @" is no property's name.");
                return nil;
            }
        }

        [condition setTrail:trail];
    }

    var definition = [list objectForKey:@"definition"];

    if (definition != nil)
    {
        [condition setDefinition:ORMPlanIsString(definition) ? [defined objectForKey:definition] : nil];

        if ([condition definition] == nil)
        {
            failure.error = ORMPlanError(ORMPlanSaid(definition) + @" is no set defined before it is used.");
            return nil;
        }
    }
    else if ([list objectForKey:@"plan"] != nil)
    {
        [condition setPlan:ORMReadPlan([list objectForKey:@"plan"], defined, failure)];

        if ([condition plan] == nil)
            return nil;
    }

    if ([list objectForKey:@"pairs"] != nil)
    {
        var listed = [list objectForKey:@"pairs"],
            pairs = [];

        for (var i = 0; i < [listed count]; i++)
        {
            var pair = listed[i];

            if (!ORMPlanIsArray(pair) || pair.length !== 2)
            {
                failure.error = ORMPlanError(@"a pair is two paths.");
                return nil;
            }

            var ours = ORMReadPath(pair[0], failure),
                theirs = ours != nil ? ORMReadPath(pair[1], failure) : nil;

            if (theirs == nil)
                return nil;

            pairs.push([ours, theirs]);
        }

        [condition setPairs:pairs];
    }

    var binding = [list objectForKey:@"binding"];

    if (binding != nil && !ORMPlanIsName(binding))
    {
        failure.error = ORMPlanError(ORMPlanSaid(binding) + @" is no variable's name.");
        return nil;
    }

    [condition setBoundVariable:binding];
    [condition setIsOptional:ORMPlanBool([list objectForKey:@"optional"])];

    return condition;
};

/* A plan's property list, the sets visible to it (those of the plans it is
   in) by name. */
var ORMReadPlan = function(list, defined, failure)
{
    if (!ORMPlanIsDictionary(list))
    {
        failure.error = ORMPlanError(@"a plan is a dictionary.");
        return nil;
    }

    /* Its sets, each seeing those before it. */
    var visible = [CPMutableDictionary dictionaryWithDictionary:defined],
        definitions = [],
        definitionList = [list objectForKey:@"definitions"];

    if (definitionList != nil && !ORMPlanIsArray(definitionList))
    {
        failure.error = ORMPlanError(@"its definitions are a list.");
        return nil;
    }

    definitionList = definitionList || [];

    for (var i = 0; i < definitionList.length; i++)
    {
        var item = definitionList[i],
            name = ORMPlanIsDictionary(item) ? [item objectForKey:@"name"] : nil;

        if (!ORMPlanIsName(name) || [visible objectForKey:name] != nil)
        {
            failure.error = ORMPlanError(ORMPlanSaid(name != nil ? name : item) + @" is no name of a set, or one defined twice.");
            return nil;
        }

        var body = ORMReadPlan([item objectForKey:@"plan"], visible, failure);

        if (body == nil)
            return nil;

        var definition = [ORMPlanDefinition definitionNamed:name plan:body];

        definitions.push(definition);
        [visible setObject:definition forKey:name];
    }

    var entity = [list objectForKey:@"entity"];

    if (entity != nil && !ORMPlanIsName(entity))
    {
        failure.error = ORMPlanError(ORMPlanSaid(entity) + @" is no entity's name.");
        return nil;
    }

    var condition = nil;

    if ([list objectForKey:@"condition"] != nil)
    {
        condition = ORMReadCondition([list objectForKey:@"condition"], visible, failure);

        if (condition == nil)
            return nil;
    }

    var columns = [],
        columnList = [list objectForKey:@"columns"] || [];

    for (var i = 0; i < [columnList count]; i++)
    {
        var item = columnList[i];

        if (ORMPlanIsDictionary(item) && [item objectForKey:@"value"] != nil)
        {
            var value = ORMReadValueIn([item objectForKey:@"value"], visible, failure);

            if (value == nil)
                return nil;

            columns.push([ORMPlanColumn columnTitled:[item objectForKey:@"title"] node:[item objectForKey:@"node"] value:value]);
            continue;
        }

        var path = ORMPlanIsDictionary(item) ? ORMReadPath([item objectForKey:@"path"], failure) : nil,
            identifier = ORMPlanIsDictionary(item) ? [item objectForKey:@"identifier"] : nil;

        if (path == nil || (identifier != nil && !ORMPlanIsName(identifier)))
        {
            if (path != nil || failure.error == nil)
                failure.error = ORMPlanError(@"a column has a path, and an identifier's name.");

            return nil;
        }

        var trail = [item objectForKey:@"trail"],
            keys = ORMPlanIsArray(trail) ? trail : [];

        for (var k = 0; k < keys.length; k++)
        {
            if (!ORMPlanIsName(keys[k]))
            {
                failure.error = ORMPlanError(ORMPlanSaid(keys[k]) + @" is no property's name.");
                return nil;
            }
        }

        var read = [ORMPlanColumn columnTitled:[item objectForKey:@"title"] node:[item objectForKey:@"node"] path:path
                                         trail:ORMPlanIsArray(trail) ? trail : nil identifier:identifier],
            parts = [item objectForKey:@"identifierParts"],
            partList = ORMPlanIsArray(parts) ? parts : [];

        for (var p = 0; p < partList.length; p++)
        {
            var partKeys = ORMPlanIsArray(partList[p]) ? partList[p] : [[CPNull null]];

            for (var k = 0; k < partKeys.length; k++)
            {
                if (!ORMPlanIsName(partKeys[k]))
                {
                    failure.error = ORMPlanError(@"a column's identifying parts are key paths of names.");
                    return nil;
                }
            }
        }

        [read setIdentifierParts:ORMPlanIsArray(parts) ? parts : nil];
        columns.push(read);
    }

    var sorts = [],
        sortList = [list objectForKey:@"sorts"] || [];

    for (var i = 0; i < [sortList count]; i++)
    {
        var item = sortList[i],
            path = ORMPlanIsDictionary(item) ? ORMReadPath([item objectForKey:@"path"], failure) : nil;

        if (path == nil)
        {
            if (failure.error == nil)
                failure.error = ORMPlanError(@"a sort has a path.");

            return nil;
        }

        sorts.push([ORMPlanSort sortBy:path ascending:ORMPlanBool([item objectForKey:@"ascending"])]);
    }

    var rowSorts = [],
        rowSortList = [list objectForKey:@"rowSorts"] || [];

    for (var i = 0; i < [rowSortList count]; i++)
    {
        var item = rowSortList[i],
            column = ORMPlanIsDictionary(item) ? [item objectForKey:@"column"] : nil;

        if (!ORMPlanIsString(column))
        {
            failure.error = ORMPlanError(@"a row sort names its column's node.");
            return nil;
        }

        rowSorts.push([ORMPlanSort sortByColumnOf:column ascending:ORMPlanBool([item objectForKey:@"ascending"])]);
    }

    var plan = [ORMQueryPlan planReading:entity where:condition columns:columns sorts:sorts
                                   notes:[list objectForKey:@"notes"] || [] definitions:definitions];

    [plan setRowSorts:rowSorts];

    var variantList = [list objectForKey:@"variants"];

    if (variantList != nil)
    {
        if (!ORMPlanIsArray(variantList) || variantList.length < 2)
        {
            failure.error = ORMPlanError(@"its variants are a list of two or more plans.");
            return nil;
        }

        var variants = [];

        for (var i = 0; i < variantList.length; i++)
        {
            var variant = ORMReadPlan(variantList[i], visible, failure);

            if (variant == nil)
                return nil;

            if ([[variant columns] count] !== [columns count])
            {
                failure.error = ORMPlanError(@"its variants list its columns.");
                return nil;
            }

            variants.push(variant);
        }

        [plan setVariants:variants];

        var outerList = [list objectForKey:@"outerColumns"];

        if (outerList != nil)
        {
            var outer = [CPMutableIndexSet indexSet],
                indexes = ORMPlanIsArray(outerList) ? outerList : [@"?"];

            for (var i = 0; i < indexes.length; i++)
            {
                if (typeof indexes[i] !== "number" || indexes[i] < 0 || indexes[i] >= [columns count])
                {
                    failure.error = ORMPlanError(@"its outer columns are indexes of its columns.");
                    return nil;
                }

                [outer addIndex:indexes[i]];
            }

            [plan setOuterColumns:outer];
        }
    }

    return plan;
};

/* The property list with each parameter (a dictionary naming one) found:
   its name into found.names; with found.values, its value as a constant in
   its place, or found.missing named where it has none. */
var ORMPlanReplaceParameters = function(list, found)
{
    if (ORMPlanIsDictionary(list))
    {
        var parameter = [list objectForKey:@"parameter"];

        if (parameter != nil)
        {
            [found.names addObject:parameter];

            if (found.values == nil)
                return list;

            var value = [found.values objectForKey:parameter];

            if (!ORMPlanIsString(value))
            {
                if (found.missing == nil)
                    found.missing = parameter;

                return list;
            }

            return @{ @"constant": value, @"type": [list objectForKey:@"type"] };
        }

        var copy = @{},
            keys = [list allKeys];

        for (var i = 0; i < keys.length; i++)
            [copy setObject:ORMPlanReplaceParameters([list objectForKey:keys[i]], found) forKey:keys[i]];

        return copy;
    }

    if (ORMPlanIsArray(list))
    {
        var copy = [];

        for (var i = 0; i < list.length; i++)
            copy.push(ORMPlanReplaceParameters(list[i], found));

        return copy;
    }

    return list;
};

#pragma mark What the plan reads, and its property lists

@implementation ORMPlanDefinition (ORMQueryPlan)

/* A bag's column's title, by its node. */
- (CPString)columnTitleOf:(CPString)nodeId
{
    var columns = [_plan columns];

    for (var i = 0; i < [columns count]; i++)
        if ([columns[i] nodeId] === (nodeId || @""))
            return [columns[i] title];

    return nodeId;
}

@end

@implementation ORMPlanCondition (ORMQueryPlan)

/* What the condition reads, into trails; NO where it reads what no path
   says. */
- (BOOL)collectTrailsWith:(CPDictionary)bound into:(CPSet)trails bags:(BOOL)bags
{
    switch (_kind)
    {
        case ORMPlanAnd:
        case ORMPlanOr:
            var ok = YES;

            for (var i = 0; i < [_operands count]; i++)
                ok = [_operands[i] collectTrailsWith:bound into:trails bags:bags] && ok;

            return ok;

        case ORMPlanNot:
            return _operand == nil || [_operand collectTrailsWith:bound into:trails bags:bags];

        case ORMPlanCompare:
            if (!bags && ([_left usesBag] || [_right usesBag]))
                return NO;

            var paths = (_left ? [_left paths] : []).concat(_right ? [_right paths] : []);

            for (var i = 0; i < paths.length; i++)
                [paths[i] addTrailWith:bound to:trails];

            return YES;

        case ORMPlanNotNull:
        case ORMPlanIsOf:
            [_path addTrailWith:bound to:trails];
            return YES;

        case ORMPlanSame:
            [_path addTrailWith:bound to:trails];
            [_otherPath addTrailWith:bound to:trails];
            return YES;

        case ORMPlanAmong:
            [_path addTrailWith:bound to:trails];
            return YES;

        case ORMPlanExists:
        case ORMPlanCount:
        case ORMPlanAggregate:
        case ORMPlanMaybe:
            var collection = [_path trailWith:bound];

            if (collection == nil)
                return NO;

            [trails addObject:collection];

            var inner = [CPMutableDictionary dictionaryWithDictionary:bound];

            if (_variable != nil)
                [inner setObject:collection forKey:_variable];

            if (_valuePath != nil)
            {
                var value = [_valuePath trailWith:inner];

                if ([value count] > 0)
                    [trails addObject:value];
            }

            return _operand == nil || [_operand collectTrailsWith:inner into:trails bags:bags];

        case ORMPlanMatches:
            return NO;
    }

    return NO;
}

/* What the condition reads, as -collectTrailsWith:into:bags:, its bags'
   aggregates read already (their group paths are what is compared). */
- (BOOL)collectTrailsAllowingBagsInto:(CPSet)trails
{
    return [self collectTrailsWith:@{} into:trails bags:YES];
}

/* The variables bound where the condition binds them, to their trails. */
- (void)addBindingsWith:(CPDictionary)bound to:(CPMutableDictionary)all
{
    var inner = [CPMutableDictionary dictionaryWithDictionary:bound];

    if (_variable != nil && _kind !== ORMPlanMatches)
    {
        var collection = [_path trailWith:bound];

        if (collection != nil)
        {
            [inner setObject:collection forKey:_variable];
            [all setObject:collection forKey:_variable];
        }
    }

    for (var i = 0; i < [_operands count]; i++)
        [_operands[i] addBindingsWith:inner to:all];

    [_operand addBindingsWith:inner to:all];
}

/* The bags its values aggregate, its operands' too. */
- (void)addBagValuesTo:(CPArray)into
{
    [_left addBagValuesTo:into];
    [_right addBagValuesTo:into];

    for (var i = 0; i < [_operands count]; i++)
        [_operands[i] addBagValuesTo:into];

    [_operand addBagValuesTo:into];
}

- (id)listed
{
    var list = @{};

    [list setObject:ORMPlanKindNames()[_kind] forKey:@"kind"];

    if (_operands != nil)
    {
        var operands = [];

        for (var i = 0; i < [_operands count]; i++)
            operands.push([_operands[i] listed]);

        [list setObject:operands forKey:@"operands"];
    }

    if (_operand != nil)
        [list setObject:[_operand listed] forKey:@"operand"];

    if (_left != nil)
        [list setObject:[_left listed] forKey:@"left"];

    if (_right != nil)
        [list setObject:[_right listed] forKey:@"right"];

    if (_comparison != nil)
        [list setObject:_comparison forKey:@"comparison"];

    if (_path != nil)
        [list setObject:[_path listed] forKey:@"path"];

    if (_otherPath != nil)
        [list setObject:[_otherPath listed] forKey:@"otherPath"];

    if (_variable != nil)
        [list setObject:_variable forKey:@"variable"];

    if (_kind === ORMPlanCount)
        [list setObject:_number forKey:@"number"];

    if (_function != nil)
        [list setObject:_function forKey:@"function"];

    if (_valuePath != nil)
        [list setObject:[_valuePath listed] forKey:@"valuePath"];

    if (_constant != nil)
        [list setObject:[_constant listed] forKey:@"constant"];

    if (_entityName != nil)
        [list setObject:_entityName forKey:@"entity"];

    if (_trail != nil)
        [list setObject:_trail forKey:@"trail"];

    if (_definition != nil)
        [list setObject:[_definition name] forKey:@"definition"];
    else if ([self plan] != nil)
        [list setObject:[[self plan] propertyList] forKey:@"plan"];

    if (_pairs != nil)
    {
        var pairs = [];

        for (var i = 0; i < [_pairs count]; i++)
            pairs.push([[_pairs[i][0] listed], [_pairs[i][1] listed]]);

        [list setObject:pairs forKey:@"pairs"];
    }

    if (_boundVariable != nil)
        [list setObject:_boundVariable forKey:@"binding"];

    if (_isOptional)
        [list setObject:YES forKey:@"optional"];

    return list;
}

@end

@implementation ORMPlanValue (ORMQueryPlan)

/* The bags the value aggregates, its operands' too. */
- (void)addBagValuesTo:(CPArray)into
{
    if (_bag != nil)
        into.push(self);

    var operands = (_operands || []).concat(_alsoValues || []);

    for (var i = 0; i < operands.length; i++)
        [operands[i] addBagValuesTo:into];

    [_windowValue addBagValuesTo:into];
    [_windowOtherValue addBagValuesTo:into];
}

- (id)listed
{
    if (_operands != nil)
    {
        var operands = [];

        for (var i = 0; i < [_operands count]; i++)
            operands.push([_operands[i] listed]);

        return @{ @"apply": _function, @"to": operands };
    }

    if (_bag != nil)
    {
        var list = @{ @"aggregate": _function, @"in": [_bag name], @"where": _groupColumn || @"",
                      @"is": [_groupPath listed] || @{ @"steps": [] } };

        if (_column != nil)
            [list setObject:_column forKey:@"of"];

        if ([_alsoColumns count] > 0)
        {
            var values = [];

            for (var i = 0; i < [_alsoValues count]; i++)
                values.push([_alsoValues[i] listed]);

            [list setObject:_alsoColumns forKey:@"alsoWhere"];
            [list setObject:values forKey:@"alsoAre"];
        }

        if (_windowColumn != nil)
        {
            [list setObject:_windowColumn forKey:@"window"];
            [list setObject:_windowComparison forKey:@"windowIs"];
            [list setObject:[_windowValue listed] forKey:@"than"];

            if (_membersKey != nil)
                [list setObject:_membersKey forKey:@"members"];
        }

        if (_windowOtherComparison != nil)
        {
            [list setObject:_windowOtherComparison forKey:@"windowAlsoIs"];
            [list setObject:[_windowOtherValue listed] forKey:@"alsoThan"];
        }

        return list;
    }

    if (_parameterName != nil)
        return @{ @"parameter": _parameterName, @"type": _attributeType };

    return _path != nil ? @{ @"path": [_path listed] } : @{ @"constant": _text, @"type": _attributeType };
}

@end

@implementation ORMPlanPath (ORMQueryPlan)

/* The keys a path reads from the object read: its variable's collection's
   first. nil where its variable is bound nowhere this walk sees. */
- (CPArray)trailWith:(CPDictionary)bound
{
    if (_variable == nil)
        return [self keys];

    var base = [bound objectForKey:_variable];

    return base != nil ? [base arrayByAddingObjectsFromArray:[self keys]] : nil;
}

/* The path's trail, into trails when it has one. */
- (void)addTrailWith:(CPDictionary)bound to:(CPSet)trails
{
    var trail = [self trailWith:bound];

    if ([trail count] > 0)
        [trails addObject:trail];
}

- (id)listed
{
    var steps = [];

    for (var i = 0; i < [_steps count]; i++)
        steps.push([_steps[i] key] != nil ? @{ @"key": [_steps[i] key] } : @{ @"as": [_steps[i] entityName] });

    var list = @{ @"steps": steps };

    if (_variable != nil)
        [list setObject:_variable forKey:@"variable"];

    return list;
}

- (void)addVariableTo:(CPSet)set
{
    if (_variable != nil)
        [set addObject:_variable];
}

@end
