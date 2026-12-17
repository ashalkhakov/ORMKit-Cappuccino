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

/* The days from 1970-01-01 to a day of the Julian calendar, which the
   Gregorian calendar of Foundation's (ICU's) is before 15 October 1582;
   nil for no such day (the 29th of February of a year not divisible by
   four). ICU reads the days 5 to 14 October 1582, which no one lived, as
   Julian too. */
var ORMFormJulianDays = function(year, month, day)
{
    var lengths = [31, year % 4 === 0 ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];

    if (month < 1 || month > 12 || day < 1 || day > lengths[month - 1])
        return nil;

    var a = Math.floor((14 - month) / 12),
        y = year + 4800 - a,
        m = month + 12 * a - 3;

    return day + Math.floor((153 * m + 2) / 5) + 365 * y + Math.floor(y / 4) - 32083 - 2440588;
};

/* The date the text says in one of those forms; nil where it says none,
   or a day or time no calendar has (the 30th of February, hour 24). */
var ORMFormDateOf = function(text)
{
    for (var i = 0; i < ORMFormDatePatterns.length; i++)
    {
        var parts = ORMFormDatePatterns[i].exec(text);

        if (parts == nil)
            continue;

        var year = Number(parts[1]),
            month = Number(parts[2]),
            day = Number(parts[3]),
            hours = Number(parts[4] || 0),
            minutes = Number(parts[5] || 0),
            seconds = Number(parts[6] || 0),
            milliseconds = parts[7] ? Math.round(Number("0." + parts[7]) * 1000) : 0,
            moment = new Date(0);

        if (hours > 23 || minutes > 59 || seconds > 59)
            return nil;

        if (year < 1582 || (year === 1582 && (month < 10 || (month === 10 && day < 15))))
        {
            var days = ORMFormJulianDays(year, month, day);

            if (days == nil)
                return nil;

            moment = new Date(days * 86400000 + ((hours * 60 + minutes) * 60 + seconds) * 1000 + milliseconds);
        }
        else
        {
            moment.setUTCFullYear(year, month - 1, day);
            moment.setUTCHours(hours, minutes, seconds, milliseconds);

            if (moment.getUTCFullYear() !== year || moment.getUTCMonth() !== month - 1 || moment.getUTCDate() !== day)
                return nil;
        }

        var zone = parts[8];

        if (zone && zone !== "Z")
        {
            var digits = zone.substring(1).replace(":", ""),
                offset = (Number(digits.substring(0, 2)) * 60 + Number(digits.substring(2, 4) || 0)) * (zone.charAt(0) === "-" ? -1 : 1);

            moment = new Date(moment.getTime() - offset * 60000);
        }

        return moment;
    }

    return nil;
};

/* A double as an NSNumber says it: C's %0.16g, sixteen digits at most,
   trailing zeros dropped, an exponent (of two digits at least) below 1e-4
   and from 1e16 up. A whole number JavaScript holds exactly, as its digits
   (an integer's %lld). */
var ORMFormNumberText = function(number)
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
};

/* What NSDecimalNumber reads of a text: the number it starts with, a sign
   alone zero ("12abc" is 12, "-" is 0); nil where it starts with none. */
function ORMFormDecimalOf(/* CPString */ text)
{
    var parts = /^([+-]?)(\d*)(?:\.(\d*))?(?:[eE]([+-]?\d+))?/.exec(text),
        whole = parts[2],
        fraction = parts[3] || "";

    if (parts[1] === "" && whole === "" && fraction === "")
        return nil;

    if (whole === "" && fraction === "" && parts[0].indexOf(".") !== -1)
        return nil;

    return [CPDecimalNumber decimalNumberWithString:(parts[1] === "-" ? "-" : "") + (whole || "0") + (fraction ? "." + fraction : "")
        + (parts[4] !== undefined && (whole || fraction) ? "e" + parts[4] : "")];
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

        return ORMFormNumberText(value);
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
            /* ORMKit's reads the number the text starts with: "12abc" is
               12. */
            // ORMKIT: ORMFormValue takes "12abc" for 12 (NSDecimalNumber
            // reads a prefix); matched here until ORMKit refuses it.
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
            var date = ORMFormDateOf(trimmed);

            if (date == nil)
                @deref(problem) = @"Not a date.";

            return date;
    }

    return text;
}
