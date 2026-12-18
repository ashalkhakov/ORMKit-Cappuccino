/*
 * ORMFormValues.j
 * ORMKit for Cappuccino
 *
 * Translated from ORMKit's ORMRuntime/ORMFormValues.m.
 * Copyright (c) 2026 the ORMKit contributors
 * SPDX-License-Identifier: LGPL-2.1-only
 */

// Values as a form's instance holds them, and back: what ORMForm's parts
// share and an app does not see (ORMKit's ORMFormPrivate.h). The instance
// holds text, as XForms does.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import "ORMQueryPlan.j"

ORMFormErrorDomain = @"ORMFormErrorDomain";

function ORMFormError(/* CPString */ text)
{
    return [CPError errorWithDomain:ORMFormErrorDomain code:1 userInfo:@{ CPLocalizedDescriptionKey: text }];
}

/* Two digits, or four for a year. */
var ORMFormPadded = function(number, width)
{
    var text = String(number);

    while (text.length < width)
        text = "0" + text;

    return text;
};

/* xsd's lexical form of a date, in UTC: a date ("2026-11-10"), or a
   dateTime to the second ("2026-11-10T08:30:00Z"). */
var ORMFormDateText = function(date, schemaType)
{
    var day = ORMFormPadded(date.getUTCFullYear(), 4) + "-" + ORMFormPadded(date.getUTCMonth() + 1, 2) + "-"
            + ORMFormPadded(date.getUTCDate(), 2);

    if (schemaType === @"xsd:date")
        return day;

    return day + "T" + ORMFormPadded(date.getUTCHours(), 2) + ":" + ORMFormPadded(date.getUTCMinutes(), 2) + ":"
        + ORMFormPadded(date.getUTCSeconds(), 2) + "Z";
};

/* The forms a date is read in, as ORMKit's formatters read them:
   yyyy-MM-dd'T'HH:mm:ssXXXXX, yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX,
   yyyy-MM-dd'T'HH:mm:ss, yyyy-MM-dd'T'HH:mm and yyyy-MM-dd, in UTC where
   no zone is said. As those do, a field may have fewer digits ("2026-1-5",
   "8:5:3", a year "26"), a fraction any number, and a zone is "Z", "+02",
   "+0200" or "+02:00". */
var ORMFormDatePatterns = [
    /^(\d{1,4})-(\d{1,2})-(\d{1,2})T(\d{1,2}):(\d{1,2}):(\d{1,2})()(Z|[+-]\d{2}(?::?\d{2})?)$/,
    /^(\d{1,4})-(\d{1,2})-(\d{1,2})T(\d{1,2}):(\d{1,2}):(\d{1,2})\.(\d+)(Z|[+-]\d{2}(?::?\d{2})?)$/,
    /^(\d{1,4})-(\d{1,2})-(\d{1,2})T(\d{1,2}):(\d{1,2}):(\d{1,2})()()$/,
    /^(\d{1,4})-(\d{1,2})-(\d{1,2})T(\d{1,2}):(\d{1,2})()()()$/,
    /^(\d{1,4})-(\d{1,2})-(\d{1,2})()()()()()$/
];

/* A text's decimal, as ORMKit's ORMFormDecimal reads it: only where the
   whole of it is one (a sign, digits with at most one point, a complete
   exponent, spaces around); nil where it is not ("12abc", "-", "1e"). */
function ORMFormDecimalOf(/* CPString */ text)
{
    var parts = /^([+-]?)(\d*)(?:\.(\d*))?(?:[eE]([+-]?\d+))?$/.exec(text.trim());

    if (parts == nil)
        return nil;

    var whole = parts[2],
        fraction = parts[3] || "";

    if (whole === "" && fraction === "")
        return nil;

    return [CPDecimalNumber decimalNumberWithString:(parts[1] === "-" ? "-" : "") + (whole || "0") + (fraction ? "." + fraction : "")
        + (parts[4] !== undefined ? "e" + parts[4] : "")];
}

/* A value as the instance holds it: an object by its key's value, a date
   as xsd's dateTime (date), a flag "true" or "false", a number as written;
   "" for none. */
function ORMFormText(/* id */ value, /* CPString */ schemaType, /* CPString */ keyName)
{
    if (value == nil || value === [CPNull null])
        return @"";

    if (typeof value === "boolean")
    {
        if (schemaType === @"xsd:boolean")
            return value ? @"true" : @"false";

        /* An NSNumber of a BOOL's stringValue. */
        return value ? @"1" : @"0";
    }

    if (typeof value === "number")
    {
        if (schemaType === @"xsd:boolean")
            return value !== 0 ? @"true" : @"false";

        return ORMPlanNumberText(value);
    }

    if (typeof value === "string")
        return value;

    if ([value isKindOfClass:[CPManagedObject class]])
        return keyName != nil ? ORMFormText([value valueForKey:keyName], nil, nil) : @"";

    if (ORMPlanIsArray(value))
        return ORMFormText([value firstObject], schemaType, keyName);

    if ([value isKindOfClass:[CPDate class]])
        return ORMFormDateText(value, schemaType);

    if ([value isKindOfClass:[CPDecimalNumber class]])
        return schemaType === @"xsd:boolean" ? ([value boolValue] ? @"true" : @"false") : [value stringValue];

    if ([value isKindOfClass:[CPUUID class]])
        return [value UUIDString];

    return [value description];
}

/* A set of choices' keys as its element holds them: in order, space
   separated; and its text as the keys, none for "". */
function ORMFormKeysText(/* CPArray */ keys)
{
    return [[keys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "];
}

function ORMFormKeysOf(/* CPString */ text)
{
    var keys = [],
        each = (text || @"").split(/\s+/);

    for (var i = 0; i < each.length; i++)
        if (each[i].length > 0 && keys.indexOf(each[i]) === -1)
            keys.push(each[i]);

    return [keys sortedArrayUsingSelector:@selector(compare:)];
}

/* A new object's key, made where the key is a UUID or text: a new UUID
   (its text for text); nil for a key of another type, which is the
   service's to make. */
function ORMFormMadeKey(/* CPAttributeDescription */ attribute)
{
    switch ([attribute attributeType])
    {
        case CPStringAttributeType:
            return [[CPUUID UUID] UUIDString];

        case CPUUIDAttributeType:
            return [CPUUID UUID];

        default:
            return nil;
    }
}

/* The instance's text as the attribute's value: nil for "", and why not
   where it is no value of the attribute's type; the text itself where there
   is no attribute, or it is of a type kept as text. */
function ORMFormValue(/* CPString */ text, /* CPAttributeDescription */ attribute, /* @ref */ problem)
{
    if (text == nil || text.length === 0)
        return nil;

    var trimmed = text.replace(/^\s+|\s+$/g, "");

    switch ([attribute attributeType])
    {
        case CPInteger16AttributeType:
        case CPInteger32AttributeType:
        case CPInteger64AttributeType:
            /* As NSScanner's -scanLongLong:, beyond 64 bits the most there
               is. */
            if (/^[+-]?\d+$/.test(trimmed))
                return Math.max(-9223372036854775808, Math.min(9223372036854775807, Number(trimmed)));

            @deref(problem) = @"Not a whole number.";
            return nil;

        case CPDecimalAttributeType:
            var number = ORMFormDecimalOf(trimmed);

            // CAPPUCCINO: not compared with +notANumber: the fork's
            // CPDecimalCompare takes every zero for NaN.
            if (number == nil || CPDecimalIsNotANumber([number decimalValue]))
            {
                @deref(problem) = @"Not a number.";
                return nil;
            }

            return number;

        case CPDoubleAttributeType:
        case CPFloatAttributeType:
            if (/^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/.test(trimmed))
                return Number(trimmed);

            @deref(problem) = @"Not a number.";
            return nil;

        case CPBooleanAttributeType:
            if (trimmed === @"true" || trimmed === @"1")
                return YES;

            if (trimmed === @"false" || trimmed === @"0")
                return NO;

            @deref(problem) = @"Neither true nor false.";
            return nil;

        case CPUUIDAttributeType:
            var uuid = [[CPUUID alloc] initWithUUIDString:trimmed];

            if (uuid == nil)
                @deref(problem) = @"Not a UUID.";

            return uuid;

        case CPDateAttributeType:
            var date = ORMPlanDateOf(trimmed, ORMFormDatePatterns);

            if (date == nil)
                @deref(problem) = @"Not a date.";

            return date;
    }

    return text;
}
