/* Copyright (c) 2026 the ORMKit contributors. LGPL 2.1.
 *
 * The oracle: what ORMKit's own ORMRuntime answers of the fixtures, written
 * where the Objective-J tests read it as what they must answer too. It
 * links ORMRuntime, as an app does, and ODataService to serve to it.
 *
 *   Scripts/oracle.sh   (builds this against a NativeORM2 checkout's
 *                        ORMRuntime.framework and runs it)
 *
 * Tests/Fixtures/Plans.expected: for every plan in the fixtures' tables and
 * forms, where it is (the file, and the keys and indexes down to it), and
 * what the plan read back answers: its text, its property list, its
 * parameters, its trails from the object read (none where it has none), and
 * whether it lists the object read and orders its rows.
 *
 * Tests/Fixtures/Tables.expected: for every set of tables (.ormplans), what
 * it reads back as: its property list written again, each entity's rules
 * (constraint, kind of check, whether it asks a plan, keys, note, remark,
 * deontic), its derivations (with their plans' text), and its joined
 * types' members by entity.
 *
 * Tests/Fixtures/Validation.expected: for each scenario of
 * Tests/Fixtures/Validation.scenarios (objects made in a context over a
 * fixture's model: entity, values, relationships, some deleted), what
 * ORMValidator says of the objects it names (each violation, alethic and
 * deontic, and what -validate:error: answers) and whether each check
 * given holds of its object. With no plan checker, as the Objective-J
 * runtime has none yet.
 *
 * Tests/Fixtures/FormValues.expected: for each case of
 * Tests/Fixtures/FormValues.cases, what ORMFormValue makes of a text as an
 * attribute's value ({ value } as a property list says it, { problem }, or
 * neither for none), and what ORMFormText writes of a value. Both are
 * ORMRuntime's own (ORMFormPrivate.h), not installed: declared here.
 *
 * Tests/Fixtures/Computing.expected: for each case of
 * Tests/Fixtures/Computing.cases, what ORMPlanApply answers
 * (ORMComputingOracle).
 *
 * Tests/Fixtures/Requests.expected: for every plan in the tables and forms
 * of a model folder (Model/Model.momd beside them), where it is, and its
 * request to an OData service of the model (ORMQueryOData): the requests'
 * text, the query, the notes, whether it is complete, and its URL at
 * http://example.test/odata/; or why there is none.
 *
 * Tests/Fixtures/FormRequests.expected: for every form beside its model,
 * what it asks of the model's service (ORMForm+Service): the read, each
 * repeat's rows, choices and references found as requests' text; a save of
 * sample values (each element's of its type, each repeat two keyed rows)
 * as new, and as changed (other values, a row changed, one added, one
 * gone); its action's; and what three error bodies say by element.
 *
 * Tests/Fixtures/FormService.expected: for each scenario of
 * Tests/Fixtures/FormService.scenarios, what ORMFormService asks (each
 * request's method, URL, the headers a save sets, its body) of a transport
 * that answers each with the scenario's next answer, and what it answers:
 * a read's instance and ETag, choices' keys, a found key, a save's keys or
 * errors by element ("(form)" for the form's own), or why not.
 *
 * Tests/Fixtures/Served.expected: for each plan of
 * Tests/Fixtures/Served.scenarios, read from ODataKit's ODataService over
 * the scenarios' population (objects made as Validation.scenarios's, then
 * saved), page by page: the request's text, every exchange (the URL asked,
 * the status, the body) in the order made, and each page's titles and rows
 * (a value as JSON says it, else { null }, { decimal }, { date }). The
 * Objective-J test replays the exchanges, so a URL it asks that is not
 * recorded fails it. ODataService is the oracle's only other link.
 *
 * Tests/Fixtures/Forms.expected: for every form (.ormform), what its
 * contract answers (ORMFormOracle: its elements, inputs, choices and their
 * plans for given values, references found by values, repeats, parts,
 * groups; an instance given nothing and given its inputs; a row read as
 * an instance; aggregates over rows; values read on their own; and where
 * a refused save's errors are said), its repeats' and parts' the same.
 */
#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>
#import <ORMRuntime/ORMRuntime.h>
#import <ODataKit/ODataTransport.h>
#import <ODataService/ODataService.h>

NSString *ORMFormText(id value, NSString *schemaType, NSString *keyName);
NSArray<NSString *> *ORMFormKeysOf(NSString *text);
id ORMFormValue(NSString *text, NSAttributeDescription *attribute, NSString **problem);

/* Whether a property list is a plan: a dictionary with columns, reading an
 * entity or a union. */
static BOOL
ORMIsPlanList(id list)
{
	return [list isKindOfClass:[NSDictionary class]] && [list objectForKey:@"columns"] != nil
		&& ([list objectForKey:@"entity"] != nil || [list objectForKey:@"variants"] != nil);
}

/* What the form's values are, both ways. */
@interface ORMFormValuesOracle : NSObject
- (NSDictionary *)answersOf:(NSDictionary *)cases;
- (id)valueOf:(NSDictionary *)given;
@end

@implementation ORMFormValuesOracle

/* A value as a property list says it: a decimal its text, a date its
 * seconds since 1970, a UUID its text. */
- (id)said:(id)value
{
	if ([value isKindOfClass:[NSDecimalNumber class]]) {
		return [value stringValue];
	}
	if ([value isKindOfClass:[NSDate class]]) {
		return @([value timeIntervalSince1970]);
	}
	if ([value isKindOfClass:[NSUUID class]]) {
		return [value UUIDString];
	}
	return value;
}

- (NSAttributeType)typeNamed:(NSString *)name
{
	NSDictionary *types = @{ @"Integer 64": @(NSInteger64AttributeType), @"Decimal": @(NSDecimalAttributeType),
		                     @"Double": @(NSDoubleAttributeType), @"Boolean": @(NSBooleanAttributeType),
		                     @"UUID": @(NSUUIDAttributeType), @"Date": @(NSDateAttributeType),
		                     @"String": @(NSStringAttributeType) };
	return [[types objectForKey:name] unsignedIntegerValue];
}

/* A case's value as a value of its kind. */
- (id)valueOf:(NSDictionary *)given
{
	NSString *kind = [given objectForKey:@"kind"];
	id value = [given objectForKey:@"value"];
	if ([kind isEqualToString:@"decimal"]) {
		return [NSDecimalNumber decimalNumberWithString:value locale:@{ NSLocaleDecimalSeparator: @"." }];
	}
	if ([kind isEqualToString:@"bool"]) {
		return @([value boolValue]);
	}
	if ([kind isEqualToString:@"double"]) {
		return @([value doubleValue]);
	}
	if ([kind isEqualToString:@"integer"]) {
		return @([value longLongValue]);
	}
	if ([kind isEqualToString:@"uuid"]) {
		return [[NSUUID alloc] initWithUUIDString:value];
	}
	if ([kind isEqualToString:@"null"]) {
		return [NSNull null];
	}
	return value;
}

- (NSDictionary *)answersOf:(NSDictionary *)cases
{
	NSMutableArray *values = [NSMutableArray array];
	for (NSDictionary *each in [cases objectForKey:@"values"]) {
		NSAttributeDescription *attribute = [[NSAttributeDescription alloc] init];
		attribute.attributeType = [self typeNamed:[each objectForKey:@"type"]];
		NSString *problem = nil;
		id value = ORMFormValue([each objectForKey:@"text"], attribute, &problem);
		NSMutableDictionary *answer = [NSMutableDictionary dictionary];
		if (value != nil) {
			[answer setObject:[self said:value] forKey:@"value"];
		}
		if (problem != nil) {
			[answer setObject:problem forKey:@"problem"];
		}
		[values addObject:answer];
	}
	NSMutableArray *texts = [NSMutableArray array];
	for (NSDictionary *each in [cases objectForKey:@"texts"]) {
		[texts addObject:ORMFormText([self valueOf:each], [each objectForKey:@"type"], nil)];
	}
	return @{ @"values": values, @"texts": texts };
}

@end

/* Tests/Fixtures/Computing.expected: for each case of
 * Tests/Fixtures/Computing.cases (a function and its values, each of a
 * kind), what ORMPlanApply answers: its kind and its value as text, a
 * number's and a date's (its seconds since 1970) as %.17g, which brings
 * it back exactly whatever a property list writer does with reals. */
@interface ORMComputingOracle : NSObject
- (NSArray *)answersOf:(NSArray *)cases;
@end

@implementation ORMComputingOracle

- (NSDictionary *)answerOf:(id)value
{
	if (value == nil) {
		return @{ @"kind": @"nil" };
	}
	if ([value isKindOfClass:[NSDecimalNumber class]]) {
		return @{ @"kind": @"decimal", @"value": [value stringValue] };
	}
	if ([value isKindOfClass:[NSNumber class]]) {
		return @{ @"kind": @"number", @"value": [NSString stringWithFormat:@"%.17g", [value doubleValue]] };
	}
	if ([value isKindOfClass:[NSDate class]]) {
		return @{ @"kind": @"date", @"value": [NSString stringWithFormat:@"%.17g", [value timeIntervalSince1970]] };
	}
	return @{ @"kind": @"string", @"value": [value description] };
}

- (NSArray *)answersOf:(NSArray *)cases
{
	ORMFormValuesOracle *values = [[ORMFormValuesOracle alloc] init];
	NSMutableArray *answers = [NSMutableArray array];
	for (NSDictionary *each in cases) {
		NSMutableArray *given = [NSMutableArray array];
		for (NSDictionary *value in [each objectForKey:@"values"]) {
			[given addObject:[values valueOf:value]];
		}
		[answers addObject:[self answerOf:ORMPlanApply([each objectForKey:@"function"], given)]];
	}
	return answers;
}

@end

@interface ORMForm (ORMFormPrivate)
- (NSString *)sourceElement;
- (NSString *)sourceGroup;
- (ORMFormElement *)subtypeElement;
- (BOOL)noneIdentifying:(NSString *)name in:(NSDictionary *)values;
+ (NSArray<NSString *> *)errorPrefixesOf:(NSArray<ORMForm *> *)forms after:(NSString *)prefix;
@end

/* What a form's contract answers, made of the form alone: the same values,
 * rows and errors are made of it in Tests/ORMFormTest.j. A property list
 * holds no nil: "(nil)" says none. */
@interface ORMFormOracle : NSObject
- (NSDictionary *)answersOf:(ORMForm *)form;
@end

@implementation ORMFormOracle

- (id)orNull:(id)value
{
	return value ?: @"(nil)";
}

- (NSString *)textOf:(ORMQueryPlan *)plan error:(NSError *)error
{
	return plan != nil ? [plan text] : [@"error: " stringByAppendingString:[error localizedDescription] ?: @"none"];
}

- (NSDictionary *)elementOf:(ORMFormElement *)element
{
	NSMutableArray *labels = [NSMutableArray array];
	for (NSString *item in element.items ?: @[]) {
		[labels addObject:[element labelOfItem:item]];
	}
	return @{ @"name": element.name, @"kind": element.kind, @"schemaType": element.schemaType,
		      @"column": element.column == NSNotFound ? @(-1) : @(element.column),
		      @"part": element.part == NSNotFound ? @(-1) : @(element.part),
		      @"entityName": [self orNull:element.entityName], @"keyName": [self orNull:element.keyName],
		      @"written": @(element.written), @"many": @(element.many), @"role": element.role, @"given": @(element.given),
		      @"label": element.label, @"hint": [self orNull:element.hint], @"required": @(element.required),
		      @"items": [self orNull:element.items], @"itemLabels": [self orNull:element.itemLabels], @"labelsOfItems": labels,
		      @"labelOfNone": [self orNull:[element labelOfItem:@"none-such"]], @"path": [self orNull:element.path],
		      @"group": [self orNull:element.group], @"subtype": [self orNull:element.subtype],
		      @"identifies": [self orNull:element.identifies], @"aggregate": [self orNull:element.aggregate],
		      @"read": element.read != nil ? [element.read text] : @"(nil)", @"readColumn": @(element.readColumn) };
}

/* Every element given a value: "7". */
- (NSDictionary *)sevensOf:(ORMForm *)form
{
	NSMutableDictionary *values = [NSMutableDictionary dictionary];
	for (ORMFormElement *element in form.elements) {
		[values setObject:@"7" forKey:element.name];
	}
	return values;
}

/* A row of the read: each element's column a value of its type, a part's
 * column parts. */
- (NSArray *)rowOf:(ORMForm *)form
{
	NSInteger last = -1;
	for (ORMFormElement *element in form.elements) {
		last = element.column != NSNotFound ? MAX(last, (NSInteger)element.column) : last;
	}
	NSMutableArray *row = [NSMutableArray array];
	for (NSInteger column = 0; column <= last; column++) {
		id value = [NSString stringWithFormat:@"text %ld", (long)column];
		for (ORMFormElement *element in form.elements) {
			if ((NSInteger)element.column != column) {
				continue;
			}
			if (element.part != NSNotFound) {
				value = @[ @"part 0", @"part 1", @"part 2" ];
			} else if ([element.schemaType isEqualToString:@"xsd:integer"]) {
				value = @(column + 40);
			} else if ([element.schemaType isEqualToString:@"xsd:decimal"]) {
				value = @(column + 0.5);
			} else if ([element.schemaType isEqualToString:@"xsd:boolean"]) {
				value = @(column % 2 == 0);
			} else if ([element.schemaType hasPrefix:@"xsd:date"]) {
				value = [NSDate dateWithTimeIntervalSince1970:1794299415 + column];
			}
		}
		[row addObject:value];
	}
	return row;
}

/* The instance given nothing, each repeat three rows: each element of a
 * row "1.5", "2" and "abc" in turn. */
- (NSDictionary *)rowsInstanceOf:(ORMForm *)form
{
	NSMutableDictionary *instance = [[form instanceGiven:@{}] mutableCopy];
	for (NSString *name in [form repeatNames]) {
		NSMutableArray *rows = [NSMutableArray array];
		for (NSString *text in @[ @"1.5", @"2", @"abc" ]) {
			NSMutableDictionary *row = [NSMutableDictionary dictionary];
			for (ORMFormElement *element in [form repeatNamed:name].elements) {
				[row setObject:text forKey:element.name];
			}
			[rows addObject:row];
		}
		[instance setObject:rows forKey:name];
	}
	return instance;
}

/* Rows of each element read on its own: two, of three columns. */
- (NSDictionary *)ownRowsOf:(ORMForm *)form
{
	NSMutableDictionary *rows = [NSMutableDictionary dictionary];
	for (ORMFormElement *element in form.elements) {
		if (element.read != nil) {
			[rows setObject:@[ @[ @"b", @"k2", @12 ], @[ @"a", @"k1", @"k1" ] ] forKey:element.name];
		}
	}
	return rows;
}

/* Errors of a refused save, made of the form's elements: a rule over its
 * first two elements; one of its messages' rules at its key; a value
 * missing of its first element entered; one of its first given. */
- (NSArray *)errorsOf:(ORMForm *)form
{
	NSArray *elements = form.elements;
	NSMutableArray *errors = [NSMutableArray array];
	NSArray *keys = [elements count] > 1 ? @[ [elements[0] name], [elements[1] name] ] : @[];
	[errors addObject:[NSError errorWithDomain:NSCocoaErrorDomain code:NSManagedObjectValidationError
	                                  userInfo:@{ NSLocalizedDescriptionKey: @"Rule one.", @"ORMConstraint": @"C1",
	                                              @"ORMKeys": keys }]];
	NSString *rule = [[form.messages allKeys] sortedArrayUsingSelector:@selector(compare:)].firstObject ?: @"C2";
	[errors addObject:[NSError errorWithDomain:NSCocoaErrorDomain code:NSManagedObjectValidationError
	                                  userInfo:@{ NSLocalizedDescriptionKey: @"Rule two.", @"ORMConstraint": rule,
	                                              @"ORMKeys": @[], NSValidationKeyErrorKey: form.keyElement ?: @"" }]];
	for (ORMFormElement *element in elements) {
		if ([element.role isEqualToString:@"entered"]) {
			[errors addObject:[NSError errorWithDomain:NSCocoaErrorDomain code:NSValidationMissingMandatoryPropertyError
			                                  userInfo:@{ NSLocalizedDescriptionKey: @"It is missing.",
			                                              NSValidationKeyErrorKey: element.name }]];
			break;
		}
	}
	for (ORMFormElement *element in elements) {
		if ([element.role isEqualToString:@"given"]) {
			[errors addObject:[NSError errorWithDomain:NSCocoaErrorDomain code:NSManagedObjectValidationError
			                                  userInfo:@{ NSLocalizedDescriptionKey: @"Rule four.", NSValidationKeyErrorKey: element.name }]];
			break;
		}
	}
	return errors;
}

/* What a refused save's errors say by element; a property list read back
 * by Cappuccino's reader takes an empty key for false: the form's own are
 * under "(form)". */
- (NSDictionary *)errorsSaidOf:(NSDictionary *)errors
{
	NSMutableDictionary *said = [errors mutableCopy];
	if ([said objectForKey:@""] != nil) {
		[said setObject:[said objectForKey:@""] forKey:@"(form)"];
		[said removeObjectForKey:@""];
	}
	return said;
}

- (NSDictionary *)answersOf:(ORMForm *)form
{
	NSMutableDictionary *answers = [NSMutableDictionary dictionary];
	NSMutableArray *elements = [NSMutableArray array];
	for (ORMFormElement *element in form.elements) {
		[elements addObject:[self elementOf:element]];
	}
	[answers setObject:elements forKey:@"elements"];
	[answers setObject:[self orNull:form.name] forKey:@"name"];
	[answers setObject:form.entityName forKey:@"entityName"];
	[answers setObject:[self orNull:form.keyElement] forKey:@"keyElement"];
	[answers setObject:form.readPlan != nil ? [form.readPlan text] : @"(nil)" forKey:@"readPlan"];
	[answers setObject:[form inputNames] forKey:@"inputNames"];
	NSDictionary *sevens = [self sevensOf:form];
	NSMutableDictionary *choices = [NSMutableDictionary dictionary];
	for (NSString *name in [form choiceNames]) {
		NSError *none = nil, *given = nil;
		ORMQueryPlan *all = [form choicesPlanNamed:name values:@{} error:&none];
		ORMQueryPlan *by = [form choicesPlanNamed:name values:sevens error:&given];
		[choices setObject:@{ @"dependsOn": [form elementsChoicesDependOn:name], @"none": [self textOf:all error:none],
		                      @"given": [self textOf:by error:given] } forKey:name];
	}
	[answers setObject:[form choiceNames] forKey:@"choiceNames"];
	[answers setObject:choices forKey:@"choices"];
	NSError *noChoices = nil;
	[answers setObject:[self textOf:[form choicesPlanNamed:@"none-such" values:@{} error:&noChoices] error:noChoices]
	            forKey:@"noChoices"];
	NSMutableDictionary *identified = [NSMutableDictionary dictionary];
	for (NSString *name in [form identifiedNames]) {
		NSError *error = nil;
		ORMQueryPlan *plan = [form identifyPlanNamed:name values:sevens error:&error];
		[identified setObject:@{ @"elements": [form elementsIdentifying:name], @"plan": [self textOf:plan error:error],
		                         @"unfound": [form unfoundMessageNamed:name],
		                         @"noneOfNothing": @([form noneIdentifying:name in:@{}]),
		                         @"noneOfSevens": @([form noneIdentifying:name in:sevens]) } forKey:name];
	}
	[answers setObject:[form identifiedNames] forKey:@"identifiedNames"];
	[answers setObject:identified forKey:@"identified"];
	NSError *noIdentify = nil;
	[answers setObject:[self textOf:[form identifyPlanNamed:@"none-such" values:@{} error:&noIdentify] error:noIdentify]
	            forKey:@"noIdentify"];
	NSMutableDictionary *repeats = [NSMutableDictionary dictionary];
	for (NSString *name in [form repeatNames]) {
		[repeats setObject:@{ @"from": [self orNull:[form repeatFrom:name]], @"form": [self answersOf:[form repeatNamed:name]] }
		            forKey:name];
	}
	[answers setObject:[form repeatNames] forKey:@"repeatNames"];
	[answers setObject:repeats forKey:@"repeats"];
	NSMutableArray *parts = [NSMutableArray array];
	for (ORMForm *part in form.parts) {
		[parts addObject:[self answersOf:part]];
	}
	[answers setObject:parts forKey:@"parts"];
	[answers setObject:[form groups] forKey:@"groups"];
	[answers setObject:[self orNull:form.action] forKey:@"action"];
	[answers setObject:[self orNull:form.messages] forKey:@"messages"];
	[answers setObject:form.checkedWhereSubmitted forKey:@"checkedWhereSubmitted"];
	[answers setObject:[self orNull:form.linkElement] forKey:@"linkElement"];
	[answers setObject:@(form.isList) forKey:@"isList"];
	[answers setObject:[self orNull:form.subtype] forKey:@"subtype"];
	[answers setObject:[self orNull:[form sourceElement]] forKey:@"sourceElement"];
	[answers setObject:[self orNull:[form sourceGroup]] forKey:@"sourceGroup"];
	[answers setObject:[self orNull:[form subtypeElement].name] forKey:@"subtypeElement"];
	[answers setObject:[form instanceGiven:@{}] forKey:@"instanceGivenNothing"];
	NSMutableDictionary *inputs = [NSMutableDictionary dictionary];
	for (NSString *name in [form inputNames]) {
		[inputs setObject:[@"given " stringByAppendingString:name] forKey:name];
	}
	[answers setObject:[form instanceGiven:inputs] forKey:@"instanceGivenInputs"];
	NSArray *row = [self rowOf:form];
	[answers setObject:row forKey:@"row"];
	[answers setObject:[form instanceOfRow:row] forKey:@"instanceOfRow"];
	[answers setObject:[form instanceWithAggregates:[self rowsInstanceOf:form]] forKey:@"aggregated"];
	[answers setObject:[form instance:@{ @"untouched": @"yes" } withOwnReads:[self ownRowsOf:form]] forKey:@"ownReads"];
	NSArray *errors = [self errorsOf:form];
	NSMutableArray *each = [NSMutableArray array];
	for (NSError *error in errors) {
		[each addObject:[self errorsSaidOf:[form elementErrorsOf:error]]];
	}
	NSError *all = [NSError errorWithDomain:NSCocoaErrorDomain code:NSValidationMultipleErrorsError
	                               userInfo:@{ NSDetailedErrorsKey: errors, @"NSDetailedErrors": errors }];
	[answers setObject:each forKey:@"errorsEach"];
	[answers setObject:[self errorsSaidOf:[form elementErrorsOf:all]] forKey:@"errorsAll"];
	[answers setObject:[self errorsSaidOf:[form elementErrorsOf:nil]] forKey:@"errorsNone"];
	return answers;
}

@end

@interface ORMFlowWay (ORMFlowOracle)
@property (nonatomic, readonly, copy) NSString *from;
@end

/* Tests/Fixtures/Flows.expected: each flow (.ormflow) walked from each
 * entry, its first way each of those there are, then the way of the step's
 * number among those there are, up to eight: each way taken, the step it
 * comes to and what is open. The same walks are made in
 * Tests/ORMFlowSessionTest.j. */
@interface ORMFlowOracle : NSObject
- (NSDictionary *)answersOf:(id)list;
@end

@implementation ORMFlowOracle

- (id)orNil:(id)value
{
	return value ?: @"(nil)";
}

- (id)stepOf:(ORMFlowStep *)step
{
	if (step == nil) {
		return @"(nil)";
	}
	return @{ @"screen": [self orNil:step.screen], @"name": [self orNil:step.name], @"formName": [self orNil:step.formName],
		      @"listName": [self orNil:step.listName], @"given": step.given, @"key": [self orNil:step.key],
		      @"overlay": @(step.overlay), @"returned": step.returned };
}

- (id)wayOf:(ORMFlowWay *)way
{
	if (way == nil) {
		return @"(nil)";
	}
	return @{ @"from": [self orNil:way.from], @"on": [self orNil:way.on], @"control": [self orNil:way.control],
		      @"kind": [self orNil:way.kind], @"to": [self orNil:way.to] };
}

/* Where it is: the step, those open, the ways on and which each action
 * finds. */
- (NSDictionary *)whereOf:(ORMFlowSession *)flow
{
	NSMutableArray *ways = [NSMutableArray array];
	NSMutableArray *found = [NSMutableArray array];
	for (ORMFlowWay *way in [flow ways]) {
		[ways addObject:[self wayOf:way]];
		[found addObject:@[ [self wayOf:[flow wayOn:way.on control:nil]], [self wayOf:[flow wayOn:way.on control:way.control ?: @"other"]] ]];
	}
	NSMutableArray *steps = [NSMutableArray array];
	for (ORMFlowStep *step in flow.steps) {
		[steps addObject:step.screen ?: @"(nil)"];
	}
	return @{ @"step": [self stepOf:flow.step], @"steps": steps, @"ended": @(flow.ended), @"ways": ways, @"found": found,
		      @"none": [self wayOf:[flow wayOn:@"None" control:nil]] };
}

- (NSDictionary *)valuesAt:(NSInteger)n
{
	return @{ @"supplierName": [NSString stringWithFormat:@"S-%ld", (long)n], @"date": @(n), @"filter": [NSString stringWithFormat:@"f-%ld", (long)n],
		      @"order": [NSString stringWithFormat:@"o-%ld", (long)n], @"none": [NSNull null] };
}

- (NSArray *)walkOf:(ORMFlowSession *)flow from:(NSString *)entry first:(NSUInteger)first
{
	NSMutableArray *walk = [NSMutableArray array];
	NSError *error = nil;
	ORMFlowStep *begun = [flow beginAt:entry key:[@"k-" stringByAppendingString:entry] given:@{ @"g": @"given" } error:&error];
	if (begun == nil) {
		return @[ @{ @"error": [error localizedDescription] } ];
	}
	[walk addObject:[self whereOf:flow]];
	for (NSUInteger n = 0; n < 9 && !flow.ended; n++) {
		NSArray *ways = [flow ways];
		if ([ways count] == 0) {
			break;
		}
		ORMFlowWay *way = ways[(n == 0 ? first : n) % [ways count]];
		ORMFlowStep *step = [flow take:way row:[NSString stringWithFormat:@"row-%lu", (unsigned long)n]
		                        result:[NSString stringWithFormat:@"result-%lu", (unsigned long)n] values:[self valuesAt:n]];
		NSMutableDictionary *at = [[self whereOf:flow] mutableCopy];
		[at setObject:[self wayOf:way] forKey:@"taken"];
		[at setObject:[self stepOf:step] forKey:@"came"];
		[walk addObject:at];
	}
	return walk;
}

- (NSDictionary *)answersOf:(id)list
{
	NSError *error = nil;
	ORMFlowSession *flow = [[ORMFlowSession alloc] initWithPropertyList:list error:&error];
	if (flow == nil) {
		return @{ @"error": [error localizedDescription] };
	}
	NSMutableDictionary *answers = [NSMutableDictionary dictionary];
	[answers setObject:[self orNil:flow.name] forKey:@"name"];
	[answers setObject:flow.entryNames forKey:@"entryNames"];
	[answers setObject:@(flow.ended) forKey:@"endedUnbegun"];
	NSError *missing = nil;
	[answers setObject:[self stepOf:[flow beginAt:@"none-such" key:nil error:&missing]] forKey:@"noneSuch"];
	[answers setObject:[missing localizedDescription] ?: @"(nil)" forKey:@"noneSuchError"];
	[flow beginAt:nil key:nil error:NULL];
	[answers setObject:[self whereOf:flow] forKey:@"first"];
	NSMutableArray *walks = [NSMutableArray array];
	for (NSString *entry in flow.entryNames) {
		[flow beginAt:entry key:nil error:NULL];
		NSUInteger count = MAX((NSUInteger)1, [[flow ways] count]);
		for (NSUInteger first = 0; first < count; first++) {
			[walks addObject:@{ @"entry": entry, @"first": @(first), @"walk": [self walkOf:flow from:entry first:first] }];
		}
	}
	[answers setObject:walks forKey:@"walks"];
	return answers;
}

@end

/* Finds the plans in a property list and records what each answers. */
@interface ORMPlanOracle : NSObject
@property (nonatomic, readonly) NSMutableArray *entries;
- (BOOL)recordPlansIn:(id)list file:(NSString *)file at:(NSArray *)path;
@end

@implementation ORMPlanOracle

- (instancetype)init
{
	if ((self = [super init]) != nil) {
		_entries = [NSMutableArray array];
	}
	return self;
}

/* A plan is a dictionary with columns, reading an entity or a union. */
- (NSDictionary *)entryOf:(ORMQueryPlan *)plan file:(NSString *)file at:(NSArray *)path
{
	NSMutableDictionary *entry = [NSMutableDictionary dictionary];
	[entry setObject:file forKey:@"file"];
	[entry setObject:path forKey:@"at"];
	[entry setObject:[plan text] forKey:@"text"];
	[entry setObject:[plan propertyList] forKey:@"propertyList"];
	[entry setObject:[plan parameterNames] forKey:@"parameterNames"];
	NSArray *trails = [plan trailsFromRead];
	if (trails != nil) {
		[entry setObject:trails forKey:@"trailsFromRead"];
	}
	[entry setObject:@([plan listsTheObjectRead]) forKey:@"listsTheObjectRead"];
	[entry setObject:@([plan ordersItsRows]) forKey:@"ordersItsRows"];
	return entry;
}

- (BOOL)recordPlansIn:(id)list file:(NSString *)file at:(NSArray *)path
{
	if (ORMIsPlanList(list)) {
		NSError *error = nil;
		ORMQueryPlan *plan = [ORMQueryPlan planWithPropertyList:list error:&error];
		if (plan == nil) {
			fprintf(stderr, "%s %s: %s\n", [file UTF8String], [[path componentsJoinedByString:@"/"] UTF8String],
			        [[error localizedDescription] UTF8String]);
			return NO;
		}
		[_entries addObject:[self entryOf:plan file:file at:path]];
	}
	BOOL read = YES;
	if ([list isKindOfClass:[NSDictionary class]]) {
		for (NSString *key in [[list allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
			read = [self recordPlansIn:[list objectForKey:key] file:file at:[path arrayByAddingObject:key]] && read;
		}
	} else if ([list isKindOfClass:[NSArray class]]) {
		for (NSUInteger i = 0; i < [list count]; i++) {
			read = [self recordPlansIn:[list objectAtIndex:i] file:file at:[path arrayByAddingObject:@(i)]] && read;
		}
	}
	return read;
}

@end

/* Records what tables read back as. */
@interface ORMTablesOracle : NSObject
@property (nonatomic, readonly) NSMutableArray *entries;
- (BOOL)recordTables:(id)list file:(NSString *)file;
@end

@implementation ORMTablesOracle

- (instancetype)init
{
	if ((self = [super init]) != nil) {
		_entries = [NSMutableArray array];
	}
	return self;
}

- (NSDictionary *)rulesOf:(ORMTables *)tables
{
	NSMutableDictionary *rules = [NSMutableDictionary dictionary];
	for (NSString *entity in tables.rules) {
		NSMutableArray *each = [NSMutableArray array];
		for (ORMRule *rule in [tables.rules objectForKey:entity]) {
			NSMutableDictionary *said = [NSMutableDictionary dictionaryWithDictionary:@{
				@"constraint": rule.constraint ?: @"", @"kind": rule.check.kind, @"asksAPlan": @([rule.check asksAPlan]),
				@"keys": rule.keys, @"deontic": @(rule.deontic) }];
			if (rule.note != nil) {
				[said setObject:rule.note forKey:@"note"];
			}
			if (rule.remark != nil) {
				[said setObject:rule.remark forKey:@"remark"];
			}
			[each addObject:said];
		}
		[rules setObject:each forKey:entity];
	}
	return rules;
}

- (NSArray *)derivationsOf:(ORMTables *)tables
{
	NSMutableArray *derivations = [NSMutableArray array];
	for (ORMStoredDerivation *derivation in tables.derivations) {
		[derivations addObject:@{ @"text": derivation.text ?: @"", @"root": derivation.root, @"target": derivation.target,
		                          @"targets": derivation.targets, @"kind": derivation.kind, @"partial": @(derivation.partial),
		                          @"backs": derivation.backs, @"plan": [derivation.plan text] }];
	}
	return derivations;
}

- (NSDictionary *)joinedOf:(ORMTables *)tables
{
	NSMutableDictionary *joined = [NSMutableDictionary dictionary];
	for (NSString *name in tables.joined) {
		ORMJoinedType *type = [tables.joined objectForKey:name];
		NSMutableDictionary *members = [NSMutableDictionary dictionary];
		for (NSDictionary *member in type.members) {
			NSString *entity = [member objectForKey:@"entity"];
			[members setObject:[type member:entity] forKey:entity];
		}
		[joined setObject:@{ @"hub": type.hub, @"members": members } forKey:name];
	}
	return joined;
}

- (BOOL)recordTables:(id)list file:(NSString *)file
{
	NSError *error = nil;
	ORMTables *tables = [ORMTables tablesWithPropertyList:list error:&error];
	if (tables == nil) {
		fprintf(stderr, "%s: %s\n", [file UTF8String], [[error localizedDescription] UTF8String]);
		return NO;
	}
	[_entries addObject:@{ @"file": file, @"propertyList": [tables propertyList], @"rules": [self rulesOf:tables],
	                       @"derivations": [self derivationsOf:tables], @"joined": [self joinedOf:tables] }];
	return YES;
}

@end

/* Runs the validation scenarios and records what the validator says. */
@interface ORMValidationOracle : NSObject
@property (nonatomic, readonly) NSMutableArray *entries;
/* The scenario's: its objects hold their values while it lives. */
@property (nonatomic, strong) NSManagedObjectContext *context;
- (BOOL)recordScenario:(NSDictionary *)scenario fixtures:(NSString *)fixtures;
@end

@implementation ORMValidationOracle

- (instancetype)init
{
	if ((self = [super init]) != nil) {
		_entries = [NSMutableArray array];
	}
	return self;
}

/* A scenario's value as the attribute holds it: { decimal = text; } a
 * decimal. */
- (id)valueOf:(id)given
{
	if ([given isKindOfClass:[NSDictionary class]] && [given objectForKey:@"uuid"] != nil) {
		return [[NSUUID alloc] initWithUUIDString:[given objectForKey:@"uuid"]];
	}
	if ([given isKindOfClass:[NSDictionary class]] && [given objectForKey:@"decimal"] != nil) {
		return [NSDecimalNumber decimalNumberWithString:[given objectForKey:@"decimal"]
		                                         locale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
	}
	return given;
}

/* The scenario's objects in a new context, by their ids. */
- (NSDictionary *)objectsOf:(NSDictionary *)scenario model:(NSManagedObjectModel *)model
{
	NSPersistentStoreCoordinator *coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
	[coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:NULL];
	NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
	context.persistentStoreCoordinator = coordinator;
	self.context = context;
	NSMutableDictionary *objects = [NSMutableDictionary dictionary];
	for (NSDictionary *item in [scenario objectForKey:@"objects"]) {
		NSManagedObject *object = [NSEntityDescription insertNewObjectForEntityForName:[item objectForKey:@"entity"]
		                                                        inManagedObjectContext:context];
		NSDictionary *values = [item objectForKey:@"values"];
		for (NSString *key in values) {
			[object setValue:[self valueOf:[values objectForKey:key]] forKey:key];
		}
		[objects setObject:object forKey:[item objectForKey:@"id"]];
	}
	for (NSDictionary *item in [scenario objectForKey:@"objects"]) {
		NSManagedObject *object = [objects objectForKey:[item objectForKey:@"id"]];
		NSDictionary *refs = [item objectForKey:@"refs"];
		for (NSString *key in [[refs allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
			id ref = [refs objectForKey:key];
			if ([ref isKindOfClass:[NSArray class]]) {
				for (NSString *each in ref) {
					[[object mutableSetValueForKey:key] addObject:[objects objectForKey:each]];
				}
			} else {
				[object setValue:[objects objectForKey:ref] forKey:key];
			}
		}
	}
	for (NSDictionary *item in [scenario objectForKey:@"objects"]) {
		if ([[item objectForKey:@"deleted"] boolValue]) {
			[context deleteObject:[objects objectForKey:[item objectForKey:@"id"]]];
		}
	}
	return objects;
}

- (NSDictionary *)said:(NSError *)violation of:(NSManagedObject *)object
{
	NSDictionary *info = [violation userInfo];
	NSMutableDictionary *said = [NSMutableDictionary dictionaryWithDictionary:@{
		@"code": @([violation code]), @"description": [violation localizedDescription],
		@"constraint": [info objectForKey:@"ORMConstraint"], @"keys": [info objectForKey:@"ORMKeys"],
		@"verbalization": [info objectForKey:@"ORMVerbalization"],
		@"ofTheObject": @((BOOL)([info objectForKey:NSValidationObjectErrorKey] == object)) }];
	if ([info objectForKey:NSValidationKeyErrorKey] != nil) {
		[said setObject:[info objectForKey:NSValidationKeyErrorKey] forKey:@"key"];
	}
	return said;
}

- (BOOL)recordScenario:(NSDictionary *)scenario fixtures:(NSString *)fixtures
{
	NSURL *url = [NSURL fileURLWithPath:[fixtures stringByAppendingPathComponent:[scenario objectForKey:@"model"]]];
	NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:url];
	NSData *data = [NSData dataWithContentsOfFile:[fixtures stringByAppendingPathComponent:[scenario objectForKey:@"tables"]]];
	id list = data != nil ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
	ORMTables *tables = list != nil ? [ORMTables tablesWithPropertyList:list error:NULL] : nil;
	if (model == nil || tables == nil) {
		fprintf(stderr, "%s: no model or tables\n", [[scenario objectForKey:@"name"] UTF8String]);
		return NO;
	}
	NSDictionary *objects = [self objectsOf:scenario model:model];
	ORMValidator *validator = [[ORMValidator alloc] initWithTables:tables];
	validator.planChecker = nil;
	NSMutableArray *validated = [NSMutableArray array];
	for (NSString *name in [scenario objectForKey:@"validate"]) {
		NSManagedObject *object = [objects objectForKey:name];
		NSMutableArray *alethic = [NSMutableArray array];
		for (NSError *violation in [validator violationsOf:object deontic:NO]) {
			[alethic addObject:[self said:violation of:object]];
		}
		NSMutableArray *deontic = [NSMutableArray array];
		for (NSError *violation in [validator violationsOf:object deontic:YES]) {
			[deontic addObject:[self said:violation of:object]];
		}
		NSError *error = nil;
		BOOL valid = [validator validate:object error:&error];
		NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithDictionary:@{
			@"id": name, @"alethic": alethic, @"deontic": deontic, @"valid": @(valid) }];
		if (!valid) {
			[entry setObject:@([error code]) forKey:@"code"];
			[entry setObject:[error localizedDescription] forKey:@"description"];
		}
		[validated addObject:entry];
	}
	NSMutableArray *checks = [NSMutableArray array];
	for (NSArray *each in [scenario objectForKey:@"checks"]) {
		NSError *error = nil;
		ORMRuleCheck *check = [ORMRuleCheck checkWithPropertyList:[each lastObject] error:&error];
		if (check == nil) {
			fprintf(stderr, "%s: %s\n", [[scenario objectForKey:@"name"] UTF8String], [[error localizedDescription] UTF8String]);
			return NO;
		}
		[checks addObject:@([validator check:check holdsOf:[objects objectForKey:[each firstObject]]])];
	}
	[_entries addObject:@{ @"name": [scenario objectForKey:@"name"], @"validated": validated, @"checks": checks }];
	return YES;
}

@end

/* The entries as an XML property list in the fixtures. */
static BOOL
ORMWriteExpected(NSArray *entries, NSString *fixtures, NSString *name)
{
	NSError *error = nil;
	NSData *written = [NSPropertyListSerialization dataWithPropertyList:entries format:NSPropertyListXMLFormat_v1_0 options:0
	                                                              error:&error];
	NSString *out = [fixtures stringByAppendingPathComponent:name];
	if (written == nil || ![written writeToFile:out atomically:YES]) {
		fprintf(stderr, "%s: %s\n", [out UTF8String], [[error localizedDescription] UTF8String]);
		return NO;
	}
	return YES;
}

static NSURL *
ORMServiceRoot(void)
{
	return [NSURL URLWithString:@"http://example.test/odata/"];
}

/* Records each fixture plan's request to an OData service of its model. */
@interface ORMRequestOracle : NSObject
@property (nonatomic, readonly) NSMutableArray *entries;
- (void)recordPlansIn:(id)list file:(NSString *)file at:(NSArray *)path model:(NSManagedObjectModel *)model;
@end

@implementation ORMRequestOracle

- (instancetype)init
{
	if ((self = [super init]) != nil) {
		_entries = [NSMutableArray array];
	}
	return self;
}

- (NSDictionary *)entryOf:(ORMQueryPlan *)plan model:(NSManagedObjectModel *)model
{
	NSError *error = nil;
	ORMQueryOData *odata = [ORMQueryOData requestForPlan:plan model:model error:&error];
	if (odata == nil) {
		return @{ @"error": [error localizedDescription] ?: @"" };
	}
	NSMutableDictionary *entry = [NSMutableDictionary dictionary];
	[entry setObject:[odata requestText] forKey:@"text"];
	[entry setObject:[odata queryText] forKey:@"query"];
	[entry setObject:[odata notes] forKey:@"notes"];
	[entry setObject:@([odata isComplete]) forKey:@"complete"];
	NSURL *url = [odata URLWithServiceRoot:ORMServiceRoot() error:NULL];
	if (url != nil) {
		[entry setObject:[url absoluteString] forKey:@"url"];
	}
	return entry;
}

- (void)recordPlansIn:(id)list file:(NSString *)file at:(NSArray *)path model:(NSManagedObjectModel *)model
{
	if (ORMIsPlanList(list)) {
		ORMQueryPlan *plan = [ORMQueryPlan planWithPropertyList:list error:NULL];
		if (plan != nil) {
			NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithDictionary:[self entryOf:plan model:model]];
			[entry setObject:file forKey:@"file"];
			[entry setObject:path forKey:@"at"];
			[_entries addObject:entry];
		}
	}
	if ([list isKindOfClass:[NSDictionary class]]) {
		for (NSString *key in [[list allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
			[self recordPlansIn:[list objectForKey:key] file:file at:[path arrayByAddingObject:key] model:model];
		}
	} else if ([list isKindOfClass:[NSArray class]]) {
		for (NSUInteger i = 0; i < [list count]; i++) {
			[self recordPlansIn:[list objectAtIndex:i] file:file at:[path arrayByAddingObject:@(i)] model:model];
		}
	}
}

@end

/* A transport that hands each exchange to the service and keeps what it
 * answered: the URL asked, the status, the body. */
@interface ORMRecordingTransport : NSObject <ODataTransport>
@property (nonatomic, strong) id<ODataTransport> service;
@property (nonatomic, readonly) NSMutableArray *exchanges;
@end

@implementation ORMRecordingTransport

- (instancetype)init
{
	if ((self = [super init]) != nil) {
		_exchanges = [NSMutableArray array];
	}
	return self;
}

- (void)startExchange:(ODataExchange *)exchange
{
	ODataExchange *inner = [[ODataExchange alloc] initWithRequest:exchange.request target:self
	                                                       action:@selector(serviceDidFinish:)];
	inner.context = exchange;
	[self.service startExchange:inner];
}

- (void)serviceDidFinish:(ODataExchange *)inner
{
	ODataExchange *outer = inner.context;
	NSInteger status = [inner.URLResponse isKindOfClass:[NSHTTPURLResponse class]]
		? ((NSHTTPURLResponse *)inner.URLResponse).statusCode : 0;
	NSString *body = inner.data != nil ? [[NSString alloc] initWithData:inner.data encoding:NSUTF8StringEncoding] : nil;
	NSMutableDictionary *recorded = [NSMutableDictionary dictionaryWithDictionary:@{
		@"url": [inner.request.URL absoluteString], @"status": @(status), @"body": body ?: @"" }];
	if (inner.error != nil) {
		[recorded setObject:[inner.error localizedDescription] ?: @"" forKey:@"error"];
	}
	@synchronized (self) {
		[_exchanges addObject:recorded];
	}
	outer.URLResponse = inner.URLResponse;
	outer.data = inner.data;
	outer.error = inner.error;
	[outer finish];
}

@end

/* A row's value as a property list says it: JSON's own, else what it is. */
static id
ORMServedValue(id value)
{
	if (value == nil || value == [NSNull null]) {
		return @{ @"null": @YES };
	}
	if ([value isKindOfClass:[NSDecimalNumber class]]) {
		return @{ @"decimal": [value stringValue] };
	}
	if ([value isKindOfClass:[NSNumber class]] || [value isKindOfClass:[NSString class]]) {
		return value;
	}
	if ([value isKindOfClass:[NSDate class]]) {
		return @{ @"date": @([value timeIntervalSince1970]) };
	}
	return @{ @"other": [value description] };
}

/* Reads each plan of Served.scenarios from an ODataService over the
 * population, and records the exchanges and the pages. */
@interface ORMServedOracle : NSObject
@property (nonatomic, readonly) NSMutableArray *entries;
- (BOOL)recordScenarios:(NSDictionary *)list fixtures:(NSString *)fixtures;
@end

@implementation ORMServedOracle

- (instancetype)init
{
	if ((self = [super init]) != nil) {
		_entries = [NSMutableArray array];
	}
	return self;
}

- (NSArray *)pagesOf:(ORMQueryODataCursor *)cursor size:(NSUInteger)size error:(NSString **)failure
{
	NSMutableArray *pages = [NSMutableArray array];
	for (NSUInteger guard = 0; guard < 20 && ![cursor atEnd]; guard++) {
		dispatch_semaphore_t done = dispatch_semaphore_create(0);
		__block ORMQueryResult *page = nil;
		__block NSError *error = nil;
		[cursor nextPage:size completion:^(ORMQueryResult *result, NSError *failed) {
			page = result;
			error = failed;
			dispatch_semaphore_signal(done);
		}];
		if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC))) != 0) {
			*failure = @"no answer";
			return pages;
		}
		if (page == nil) {
			*failure = [error localizedDescription] ?: @"";
			return pages;
		}
		NSMutableArray *rows = [NSMutableArray array];
		for (NSArray *row in page.rows) {
			NSMutableArray *values = [NSMutableArray array];
			for (id value in row) {
				[values addObject:ORMServedValue(value)];
			}
			[rows addObject:values];
		}
		[pages addObject:@{ @"columnTitles": page.columnTitles, @"rows": rows }];
	}
	return pages;
}

- (BOOL)recordScenarios:(NSDictionary *)list fixtures:(NSString *)fixtures
{
	NSURL *url = [NSURL fileURLWithPath:[fixtures stringByAppendingPathComponent:[list objectForKey:@"model"]]];
	NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:url];
	ORMValidationOracle *population = [[ORMValidationOracle alloc] init];
	[population objectsOf:list model:model];
	NSError *error = nil;
	if (model == nil || ![population.context save:&error]) {
		fprintf(stderr, "Served.scenarios: %s\n", [[error description] UTF8String]);
		return NO;
	}
	BOOL read = YES;
	for (NSDictionary *scenario in [list objectForKey:@"scenarios"]) {
		NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithObject:[scenario objectForKey:@"name"] forKey:@"name"];
		ORMQueryPlan *plan = [ORMQueryPlan planWithPropertyList:[scenario objectForKey:@"plan"] error:&error];
		ORMQueryOData *odata = plan != nil ? [ORMQueryOData requestForPlan:plan model:model error:&error] : nil;
		if (odata == nil) {
			fprintf(stderr, "%s: %s\n", [[scenario objectForKey:@"name"] UTF8String], [[error localizedDescription] UTF8String]);
			read = NO;
			continue;
		}
		ODataService *service = [[ODataService alloc] initWithPersistentStoreCoordinator:population.context.persistentStoreCoordinator
		                                                                     serviceRoot:ORMServiceRoot()];
		if ([scenario objectForKey:@"servicePageSize"] != nil) {
			service.maxPageSize = [[scenario objectForKey:@"servicePageSize"] unsignedIntegerValue];
		}
		ORMRecordingTransport *transport = [[ORMRecordingTransport alloc] init];
		transport.service = service;
		NSString *failure = nil;
		NSArray *pages = [self pagesOf:[odata cursorWithTransport:transport serviceRoot:ORMServiceRoot()]
		                          size:[[scenario objectForKey:@"pageSize"] unsignedIntegerValue]
		                         error:&failure];
		[entry setObject:[odata requestText] forKey:@"request"];
		[entry setObject:pages forKey:@"pages"];
		[entry setObject:transport.exchanges forKey:@"exchanges"];
		if (failure != nil) {
			[entry setObject:failure forKey:@"error"];
		}
		[_entries addObject:entry];
	}
	return read;
}

@end

/* JSON as a property list says it: { null }, { decimal } where it cannot. */
static id
ORMListedJSON(id json)
{
	if (json == nil || json == [NSNull null]) {
		return @{ @"null": @YES };
	}
	if ([json isKindOfClass:[NSDecimalNumber class]]) {
		return @{ @"decimal": [json stringValue] };
	}
	if ([json isKindOfClass:[NSArray class]]) {
		NSMutableArray *listed = [NSMutableArray array];
		for (id each in json) {
			[listed addObject:ORMListedJSON(each)];
		}
		return listed;
	}
	if ([json isKindOfClass:[NSDictionary class]]) {
		NSMutableDictionary *listed = [NSMutableDictionary dictionary];
		for (NSString *key in json) {
			[listed setObject:ORMListedJSON([json objectForKey:key]) forKey:key];
		}
		return listed;
	}
	return json;
}

/* Records what a form asks of its model's OData service (ORMForm+Service):
 * its requests, its saves of sample values, and what an error body says
 * of its elements. */
@interface ORMFormServiceOracle : NSObject
- (NSDictionary *)answersOf:(ORMForm *)form model:(NSManagedObjectModel *)model;
@end

@implementation ORMFormServiceOracle

/* A sample text of the element's type, the nth. */
- (NSString *)sampleTextOf:(ORMFormElement *)element at:(NSUInteger)n
{
	NSString *type = element.schemaType ?: @"";
	if ([element.kind isEqualToString:@"subtype"]) {
		return [element.items count] > 0 ? [element.items objectAtIndex:n % [element.items count]] : @"";
	}
	if ([type isEqualToString:@"xsd:integer"] || [type hasSuffix:@"Integer"]) {
		return [NSString stringWithFormat:@"%lu", (unsigned long)n + 7];
	}
	if ([type isEqualToString:@"xsd:decimal"] || [type isEqualToString:@"xsd:double"]) {
		return [NSString stringWithFormat:@"%lu.5", (unsigned long)n + 7];
	}
	if ([type isEqualToString:@"xsd:boolean"]) {
		return n % 2 == 0 ? @"true" : @"false";
	}
	if ([type isEqualToString:@"xsd:date"]) {
		return [NSString stringWithFormat:@"2026-11-%02lu", (unsigned long)n + 10];
	}
	if ([type isEqualToString:@"xsd:dateTime"]) {
		return [NSString stringWithFormat:@"2026-11-10T08:30:%02luZ", (unsigned long)n + 15];
	}
	/* Text, or a UUID: one that is both. */
	return [NSString stringWithFormat:@"00000000-0000-4000-8000-%012lu", (unsigned long)n + 7];
}

/* The nth sample instance: each element a value of its type (a set of
 * choices two), each repeat two rows, keyed. */
- (NSMutableDictionary *)sampleInstanceOf:(ORMForm *)form at:(NSUInteger)n
{
	NSMutableDictionary *instance = [NSMutableDictionary dictionary];
	for (ORMFormElement *element in form.elements) {
		NSString *text = [self sampleTextOf:element at:n];
		if (element.many) {
			text = [NSString stringWithFormat:@"%@ %@", text, [self sampleTextOf:element at:n + 1]];
		}
		[instance setObject:text forKey:element.name];
	}
	for (NSString *name in [form repeatNames]) {
		ORMForm *repeat = [form repeatNamed:name];
		NSMutableArray *rows = [NSMutableArray array];
		for (NSUInteger row = 0; row < 2; row++) {
			NSMutableDictionary *each = [self sampleInstanceOf:repeat at:n + row];
			ORMFormElement *key = [repeat elementNamed:repeat.keyElement ?: @""];
			if (key != nil) {
				[each setObject:[self sampleTextOf:key at:row] forKey:key.name];
			}
			[rows addObject:each];
		}
		[instance setObject:rows forKey:name];
	}
	return instance;
}

- (id)listedRequest:(ORMFormRequest *)request error:(NSError *)error
{
	if (request == nil) {
		return @{ @"error": [error localizedDescription] ?: @"" };
	}
	return @{ @"method": request.method, @"path": request.path, @"headers": request.headers, @"body": ORMListedJSON(request.body) };
}

- (NSString *)textOf:(ORMQueryOData *)request error:(NSError *)error
{
	return request != nil ? [request requestText] : [@"error: " stringByAppendingString:[error localizedDescription] ?: @""];
}

- (NSDictionary *)answersOf:(ORMForm *)form model:(NSManagedObjectModel *)model
{
	NSMutableDictionary *answers = [NSMutableDictionary dictionary];
	NSMutableDictionary *first = [self sampleInstanceOf:form at:0];
	NSString *key = [first objectForKey:form.keyElement ?: @""] ?: @"7";
	NSError *error = nil;
	[answers setObject:[self textOf:[form readRequestForKey:key model:model error:&error] error:error] forKey:@"read"];
	NSMutableDictionary *repeats = [NSMutableDictionary dictionary];
	for (NSString *name in [form repeatNames]) {
		error = nil;
		[repeats setObject:[self textOf:[form rowsRequestOfRepeat:name linkedTo:key model:model error:&error] error:error] forKey:name];
	}
	[answers setObject:repeats forKey:@"repeats"];
	NSMutableDictionary *choices = [NSMutableDictionary dictionary];
	for (NSString *name in [form choiceNames]) {
		error = nil;
		[choices setObject:[self textOf:[form choicesRequestNamed:name values:first model:model error:&error] error:error] forKey:name];
	}
	[answers setObject:choices forKey:@"choices"];
	NSMutableDictionary *identify = [NSMutableDictionary dictionary];
	for (NSString *name in [form identifiedNames]) {
		error = nil;
		[identify setObject:[self textOf:[form identifyRequestNamed:name values:first model:model error:&error] error:error] forKey:name];
	}
	[answers setObject:identify forKey:@"identify"];
	/* New; then changed: other values, a row changed, one added, one gone. */
	error = nil;
	[answers setObject:[self listedRequest:[form saveRequestFor:first original:nil etag:nil model:model error:&error] error:error]
	            forKey:@"saveNew"];
	NSMutableDictionary *second = [self sampleInstanceOf:form at:1];
	if (form.keyElement != nil) {
		[second setObject:key forKey:form.keyElement];
	}
	for (NSString *name in [form repeatNames]) {
		NSArray *had = [first objectForKey:name];
		NSMutableArray *rows = [NSMutableArray arrayWithArray:[second objectForKey:name]];
		ORMForm *repeat = [form repeatNamed:name];
		if ([rows count] == 2 && repeat.keyElement != nil) {
			[[rows objectAtIndex:0] setObject:[[had objectAtIndex:0] objectForKey:repeat.keyElement] ?: @"" forKey:repeat.keyElement];
			[[rows objectAtIndex:1] setObject:[self sampleTextOf:[repeat elementNamed:repeat.keyElement] at:5] forKey:repeat.keyElement];
		}
		[second setObject:rows forKey:name];
	}
	error = nil;
	[answers setObject:[self listedRequest:[form saveRequestFor:second original:first etag:@"W/\"3\"" model:model error:&error] error:error]
	            forKey:@"saveChanged"];
	error = nil;
	[answers setObject:[self listedRequest:[form actionRequestFor:first model:model error:&error] error:error] forKey:@"action"];
	/* Refusals: a detail for each element's property and one for none;
	 * the error's own. */
	NSMutableArray *details = [NSMutableArray array];
	for (ORMFormElement *element in form.elements) {
		NSString *property = [element.path lastObject] ?: element.name;
		NSString *wire = [property length] > 0
			? [[[property substringToIndex:1] uppercaseString] stringByAppendingString:[property substringFromIndex:1]] : property;
		[details addObject:@{ @"target": wire, @"message": [NSString stringWithFormat:@"%@ is wrong.", element.name] }];
	}
	[details addObject:@{ @"target": @"Nothing", @"message": @"Nothing is wrong." }];
	NSData *detailed = [NSJSONSerialization dataWithJSONObject:@{ @"error": @{ @"code": @"400", @"message": @"No.", @"details": details } }
	                                                   options:0 error:NULL];
	NSData *plain = [@"{\"error\":{\"code\":\"409\",\"message\":\"Changed meanwhile.\"}}" dataUsingEncoding:NSUTF8StringEncoding];
	NSData *none = [@"not json" dataUsingEncoding:NSUTF8StringEncoding];
	/* The form's own under "(form)": the fork reads an empty key as false. */
	NSMutableArray *refusals = [NSMutableArray array];
	for (NSData *body in @[ detailed, plain, none ]) {
		NSMutableDictionary *said = [[form elementErrorsOfResponse:body model:model] mutableCopy];
		if ([said objectForKey:@""] != nil) {
			[said setObject:[said objectForKey:@""] forKey:@"(form)"];
			[said removeObjectForKey:@""];
		}
		[refusals addObject:said];
	}
	[answers setObject:refusals forKey:@"refusals"];
	[answers setObject:[[NSString alloc] initWithData:detailed encoding:NSUTF8StringEncoding] forKey:@"refusal"];
	[answers setObject:@{ @"first": first, @"second": second } forKey:@"samples"];
	return answers;
}

@end

/* A transport that answers each request with the next answer of a script
 * ({ status, body }; status 0, no response), and keeps the requests: the
 * method, the URL, the headers a save sets, the body as JSON. */
@interface ORMScriptedTransport : NSObject <ODataTransport>
@property (nonatomic, strong) NSMutableArray *answers;
@property (nonatomic, readonly) NSMutableArray *requests;
@end

@implementation ORMScriptedTransport

- (instancetype)init
{
	if ((self = [super init]) != nil) {
		_requests = [NSMutableArray array];
	}
	return self;
}

- (void)startExchange:(ODataExchange *)exchange
{
	NSDictionary *answer = [self.answers count] > 0 ? [self.answers firstObject] : @{ @"status": @500, @"body": @"" };
	if ([self.answers count] > 0) {
		[self.answers removeObjectAtIndex:0];
	}
	NSURLRequest *request = exchange.request;
	NSMutableDictionary *headers = [NSMutableDictionary dictionary];
	for (NSString *name in @[ @"Content-Type", @"Prefer", @"If-Match", @"Accept" ]) {
		NSString *value = [request valueForHTTPHeaderField:name];
		if (value != nil) {
			[headers setObject:value forKey:name];
		}
	}
	id body = [request.HTTPBody length] > 0 ? [NSJSONSerialization JSONObjectWithData:request.HTTPBody options:0 error:NULL] : nil;
	[_requests addObject:@{ @"method": request.HTTPMethod ?: @"GET", @"url": [request.URL absoluteString], @"headers": headers,
	                        @"body": body != nil ? ORMListedJSON(body) : @"(none)" }];
	NSInteger status = [[answer objectForKey:@"status"] integerValue];
	exchange.URLResponse = status != 0 ? [[NSHTTPURLResponse alloc] initWithURL:request.URL statusCode:status HTTPVersion:@"HTTP/1.1"
	                                                              headerFields:@{ @"Content-Type": @"application/json" }]
	                                   : nil;
	exchange.data = [[answer objectForKey:@"body"] dataUsingEncoding:NSUTF8StringEncoding];
	[exchange finish];
}

@end

/* Every string a scenario gives, at any depth. */
static void
ORMStringsOf(id value, NSMutableSet *strings)
{
	if ([value isKindOfClass:[NSString class]]) {
		[strings addObject:value];
	} else if ([value isKindOfClass:[NSArray class]]) {
		for (id each in value) {
			ORMStringsOf(each, strings);
		}
	} else if ([value isKindOfClass:[NSDictionary class]]) {
		for (id each in [value allValues]) {
			ORMStringsOf(each, strings);
		}
	}
}

/* The requests, each key made for a new object (a UUID the scenario never
 * gave) said "(made)": a new one each run. Tests/ORMFormServiceTest.j says
 * them so too. */
static id
ORMMadeKeysSaid(id value, NSSet *given)
{
	if ([value isKindOfClass:[NSString class]]) {
		return [value length] == 36 && [[NSUUID alloc] initWithUUIDString:value] != nil && ![given containsObject:value] ? @"(made)" : value;
	}
	if ([value isKindOfClass:[NSArray class]]) {
		NSMutableArray *said = [NSMutableArray array];
		for (id each in value) {
			[said addObject:ORMMadeKeysSaid(each, given)];
		}
		return said;
	}
	if ([value isKindOfClass:[NSDictionary class]]) {
		NSMutableDictionary *said = [NSMutableDictionary dictionary];
		for (id key in value) {
			[said setObject:ORMMadeKeysSaid([value objectForKey:key], given) forKey:key];
		}
		return said;
	}
	return value;
}

/* Asks ORMFormService what each scenario of FormService.scenarios asks,
 * over a scripted transport, and records the requests and the answer. */
@interface ORMFormSourceOracle : NSObject
- (NSDictionary *)answerOf:(NSDictionary *)scenario fixtures:(NSString *)fixtures;
@end

@implementation ORMFormSourceOracle

- (id)orNil:(id)value
{
	return value ?: @"(nil)";
}

/* The errors as a property list holds them: the form's own under "(form)". */
- (id)errorsSaid:(NSDictionary *)errors
{
	if (errors == nil) {
		return @"(nil)";
	}
	NSMutableDictionary *said = [errors mutableCopy];
	if ([said objectForKey:@""] != nil) {
		[said setObject:[said objectForKey:@""] forKey:@"(form)"];
		[said removeObjectForKey:@""];
	}
	return said;
}

- (id)given:(id)value
{
	return [value isEqual:@"(none)"] ? [NSNull null] : value;
}

- (NSDictionary *)answerOf:(NSDictionary *)scenario fixtures:(NSString *)fixtures
{
	NSMutableArray *forms = [NSMutableArray array];
	NSManagedObjectModel *model = nil;
	for (NSString *file in [scenario objectForKey:@"forms"]) {
		NSData *data = [NSData dataWithContentsOfFile:[fixtures stringByAppendingPathComponent:file]];
		[forms addObject:[ORMForm formWithPropertyList:[NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL]
		                                         error:NULL]];
		NSString *folder = [file stringByDeletingLastPathComponent];
		NSString *mom = [NSString stringWithFormat:@"%@/%@.momd/%@.mom", folder, [folder lastPathComponent], [folder lastPathComponent]];
		model = model ?: [[NSManagedObjectModel alloc] initWithContentsOfURL:[NSURL fileURLWithPath:[fixtures stringByAppendingPathComponent:mom]]];
	}
	ORMScriptedTransport *transport = [[ORMScriptedTransport alloc] init];
	transport.answers = [[scenario objectForKey:@"answers"] mutableCopy];
	ORMFormService *service = [[ORMFormService alloc] initWithServiceRoot:ORMServiceRoot() model:model transport:transport];
	NSString *op = [scenario objectForKey:@"op"];
	NSDictionary *values = [[scenario objectForKey:@"instances"] firstObject];
	NSString *name = [scenario objectForKey:@"choice"];
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	__block NSDictionary *answer = nil;
	if ([op isEqualToString:@"save"]) {
		NSMutableArray *originals = [NSMutableArray array], *etags = [NSMutableArray array];
		for (id each in [scenario objectForKey:@"originals"]) {
			[originals addObject:[self given:each]];
		}
		for (id each in [scenario objectForKey:@"etags"]) {
			[etags addObject:[self given:each]];
		}
		/* Each anchor's errors after its prefix: a session's own, but where
		 * the scenario gives several sessions' ("1/"). */
		NSArray *prefixes = [scenario objectForKey:@"prefixes"] ?: [ORMForm errorPrefixesOf:forms after:@""];
		[service saveForms:forms instances:[scenario objectForKey:@"instances"] originals:originals etags:etags prefixes:prefixes
		        completion:^(NSArray *keys, NSDictionary *errors, NSError *error) {
			answer = @{ @"keys": [self orNil:keys], @"errors": [self errorsSaid:errors], @"error": [self orNil:[error localizedDescription]] };
			dispatch_semaphore_signal(done);
		}];
	} else if ([op isEqualToString:@"read"]) {
		[service readKey:[scenario objectForKey:@"key"] form:[forms firstObject]
		      completion:^(NSDictionary *instance, NSString *etag, NSError *error) {
			answer = @{ @"instance": [self orNil:instance], @"etag": [self orNil:etag], @"error": [self orNil:[error localizedDescription]] };
			dispatch_semaphore_signal(done);
		}];
	} else if ([op isEqualToString:@"choices"]) {
		[service choicesNamed:name form:[forms firstObject] values:values completion:^(NSArray *keys, NSError *error) {
			answer = @{ @"keys": [self orNil:keys], @"error": [self orNil:[error localizedDescription]] };
			dispatch_semaphore_signal(done);
		}];
	} else {
		[service identifiedKeyNamed:name form:[forms firstObject] values:values completion:^(NSString *key, NSError *error) {
			answer = @{ @"key": [self orNil:key], @"error": [self orNil:[error localizedDescription]] };
			dispatch_semaphore_signal(done);
		}];
	}
	if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC))) != 0) {
		answer = @{ @"error": @"no answer" };
	}
	NSMutableSet *given = [NSMutableSet set];
	ORMStringsOf(scenario, given);
	return @{ @"name": [scenario objectForKey:@"name"], @"requests": ORMMadeKeysSaid(transport.requests, given), @"answer": answer,
	          @"unanswered": @([transport.answers count]) };
}

@end

int
main(int argc, const char *argv[])
{
	@autoreleasepool {
		if (argc != 2) {
			fprintf(stderr, "usage: oracle <Tests/Fixtures>\n");
			return 2;
		}
		NSString *fixtures = [NSString stringWithUTF8String:argv[1]];
		NSFileManager *files = [NSFileManager defaultManager];
		ORMPlanOracle *oracle = [[ORMPlanOracle alloc] init];
		ORMTablesOracle *tables = [[ORMTablesOracle alloc] init];
		ORMRequestOracle *requests = [[ORMRequestOracle alloc] init];
		NSMutableArray *formRequests = [NSMutableArray array];
		NSMutableArray *forms = [NSMutableArray array];
		NSMutableArray *flows = [NSMutableArray array];
		BOOL read = YES;
		for (NSString *file in [[files subpathsAtPath:fixtures] sortedArrayUsingSelector:@selector(compare:)]) {
			NSString *extension = [file pathExtension];
			if (![@[ @"ormplans", @"ormform", @"ormflow", @"plans" ] containsObject:extension]) {
				continue;
			}
			NSData *data = [NSData dataWithContentsOfFile:[fixtures stringByAppendingPathComponent:file]];
			id list = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
			if (list == nil) {
				fprintf(stderr, "%s: not a property list\n", [file UTF8String]);
				return 1;
			}
			read = [oracle recordPlansIn:list file:file at:@[]] && read;
			/* Plans beside their model, Model/Model.momd: their requests. */
			NSString *folder = [file stringByDeletingLastPathComponent];
			NSString *modelName = [folder lastPathComponent];
			NSString *mom = [folder length] > 0
				? [NSString stringWithFormat:@"%@/%@.momd/%@.mom", folder, modelName, modelName] : nil;
			if (mom != nil && [files fileExistsAtPath:[fixtures stringByAppendingPathComponent:mom]]) {
				NSManagedObjectModel *model = [[NSManagedObjectModel alloc]
					initWithContentsOfURL:[NSURL fileURLWithPath:[fixtures stringByAppendingPathComponent:mom]]];
				[requests recordPlansIn:list file:file at:@[] model:model];
				ORMForm *served = [extension isEqualToString:@"ormform"] ? [ORMForm formWithPropertyList:list error:NULL] : nil;
				if (served != nil) {
					[formRequests addObject:@{ @"file": file, @"model": mom,
					                           @"answers": [[[ORMFormServiceOracle alloc] init] answersOf:served model:model] }];
				}
			}
			if ([extension isEqualToString:@"ormform"]) {
				NSError *error = nil;
				ORMForm *form = [ORMForm formWithPropertyList:list error:&error];
				if (form == nil) {
					fprintf(stderr, "%s: %s\n", [file UTF8String], [[error localizedDescription] UTF8String]);
					read = NO;
				} else {
					[forms addObject:@{ @"file": file, @"answers": [[[ORMFormOracle alloc] init] answersOf:form] }];
				}
			}
			if ([extension isEqualToString:@"ormflow"]) {
				[flows addObject:@{ @"file": file, @"answers": [[[ORMFlowOracle alloc] init] answersOf:list] }];
			}
			if ([extension isEqualToString:@"ormplans"]) {
				read = [tables recordTables:list file:file] && read;
			}
		}
		ORMValidationOracle *validation = [[ORMValidationOracle alloc] init];
		NSData *scenarios = [NSData dataWithContentsOfFile:[fixtures stringByAppendingPathComponent:@"Validation.scenarios"]];
		for (NSDictionary *scenario in [NSPropertyListSerialization propertyListWithData:scenarios options:0 format:NULL
		                                                                           error:NULL]) {
			read = [validation recordScenario:scenario fixtures:fixtures] && read;
		}
		NSData *valueCases = [NSData dataWithContentsOfFile:[fixtures stringByAppendingPathComponent:@"FormValues.cases"]];
		NSDictionary *values = [[[ORMFormValuesOracle alloc] init]
			answersOf:[NSPropertyListSerialization propertyListWithData:valueCases options:0 format:NULL error:NULL]];
		NSData *valuesWritten = [NSPropertyListSerialization dataWithPropertyList:values format:NSPropertyListXMLFormat_v1_0
		                                                                  options:0 error:NULL];
		if (![valuesWritten writeToFile:[fixtures stringByAppendingPathComponent:@"FormValues.expected"] atomically:YES]) {
			return 1;
		}
		NSData *computingCases = [NSData dataWithContentsOfFile:[fixtures stringByAppendingPathComponent:@"Computing.cases"]];
		NSArray *computed = [[[ORMComputingOracle alloc] init]
			answersOf:[NSPropertyListSerialization propertyListWithData:computingCases options:0 format:NULL error:NULL]];
		ORMServedOracle *served = [[ORMServedOracle alloc] init];
		NSData *servedData = [NSData dataWithContentsOfFile:[fixtures stringByAppendingPathComponent:@"Served.scenarios"]];
		read = [served recordScenarios:[NSPropertyListSerialization propertyListWithData:servedData options:0 format:NULL error:NULL]
		                      fixtures:fixtures] && read;
		NSMutableArray *sourced = [NSMutableArray array];
		NSData *sourceData = [NSData dataWithContentsOfFile:[fixtures stringByAppendingPathComponent:@"FormService.scenarios"]];
		for (NSDictionary *scenario in [NSPropertyListSerialization propertyListWithData:sourceData options:0 format:NULL error:NULL]) {
			[sourced addObject:[[[ORMFormSourceOracle alloc] init] answerOf:scenario fixtures:fixtures]];
		}
		if (!ORMWriteExpected(oracle.entries, fixtures, @"Plans.expected")
		    || !ORMWriteExpected(sourced, fixtures, @"FormService.expected")
		    || !ORMWriteExpected(requests.entries, fixtures, @"Requests.expected")
		    || !ORMWriteExpected(served.entries, fixtures, @"Served.expected")
		    || !ORMWriteExpected(formRequests, fixtures, @"FormRequests.expected")
		    || !ORMWriteExpected(computed, fixtures, @"Computing.expected")
		    || !ORMWriteExpected(validation.entries, fixtures, @"Validation.expected")
		    || !ORMWriteExpected(tables.entries, fixtures, @"Tables.expected")
		    || !ORMWriteExpected(forms, fixtures, @"Forms.expected")
		    || !ORMWriteExpected(flows, fixtures, @"Flows.expected")) {
			return 1;
		}
		printf("%lu plans, %lu tables, %lu scenarios, %lu requests, %lu served\n", (unsigned long)[oracle.entries count],
		       (unsigned long)[tables.entries count], (unsigned long)[validation.entries count], (unsigned long)[requests.entries count],
		       (unsigned long)[served.entries count]);
		return read ? 0 : 1;
	}
}
