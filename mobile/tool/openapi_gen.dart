// Generates the Dart client from `backend_new/openapi.json`.
//
// Run from `mobile/`:
//
//     dart run tool/openapi_gen.dart
//
// It writes three files under `lib/api/generated/`, all of them marked
// GENERATED and none of them meant to be edited:
//
//   models.dart    one immutable class per schema, plus one per inline
//                  object the document declares anonymously
//   api.dart       one method per operation, returning the response type
//   contract.dart  the version numbers the client sends and was built from
//
// **Why hand-written and not `openapi_generator` / `swagger_dart_code_generator`.**
// The document is OpenAPI 3.1 written by `hono-openapi` + `zod-openapi`, and
// it uses two things the Dart generators handle badly: JSON-Schema
// nullability (`"type": ["integer", "null"]`, and `oneOf: [$ref, null]`)
// and anonymous inline objects, which both need a synthesised name. The
// Java-backed generator also drops a JVM into the toolchain for a repo that
// otherwise needs none. This file is ~600 lines, has no dependencies beyond
// `dart:io`, and the output is checked by `dart analyze` like any other
// source — the same bargain `backend_new/tools/openapi.ts` makes on the
// other side.
//
// **What the document does not describe, and what that costs here.**
// Responses only. There are no `requestBody` entries and no query
// parameters (only path parameters), because the backend validates those
// with `@hono/zod-validator`, which the generator on that side cannot read
// — see "The OpenAPI document" in AGENTS.md. So every generated method
// takes `query` as a `Map` and `body` as an `Object?`, and the shapes that
// go into them are hand-written in `lib/api/requests.dart`. Those are the
// only API shapes in this app that nothing checks, exactly as
// `webapp/types/api.ts` says of its own two.

import 'dart:convert';
import 'dart:io';

const _docPath = '../backend_new/openapi.json';
const _rootPackageJson = '../package.json';
const _outDir = 'lib/api/generated';

void main(List<String> args) {
  final doc =
      jsonDecode(File(_docPath).readAsStringSync()) as Map<String, dynamic>;
  final pkg =
      jsonDecode(File(_rootPackageJson).readAsStringSync())
          as Map<String, dynamic>;

  final gen = Generator(doc);
  gen.run();

  Directory(_outDir).createSync(recursive: true);
  File('$_outDir/models.dart').writeAsStringSync(gen.renderModels());
  File('$_outDir/api.dart').writeAsStringSync(gen.renderApi());
  File('$_outDir/contract.dart').writeAsStringSync(
    renderContract(appVersion: pkg['version'] as String, doc: doc),
  );

  // Formatted here rather than emitted pretty: this file decides what the
  // code says, `dart format` decides what it looks like, and the output is
  // read in review like any other source.
  final formatted = Process.runSync('dart', [
    'format',
    _outDir,
  ], runInShell: true);
  if (formatted.exitCode != 0) {
    stderr.writeln('openapi_gen: dart format failed\n${formatted.stderr}');
    exitCode = 1;
    return;
  }

  stdout.writeln(
    'openapi_gen: ${gen.classes.length} classes, ${gen.operations.length} operations '
    'from $_docPath (doc ${(doc['info'] as Map)['version']}, app ${pkg['version']})',
  );
}

// ---------------------------------------------------------------------------
// Dart type model
// ---------------------------------------------------------------------------

/// A resolved Dart type, with the code that reads and writes it as JSON.
class DartType {
  DartType(
    this.name, {
    this.nullable = false,
    required String Function(String expr) decode,
    String Function(String expr)? encode,
  }) : _decode = decode,
       _encode = encode ?? ((e) => e);

  final String name;
  final bool nullable;
  final String Function(String) _decode;
  final String Function(String) _encode;

  String get decl => nullable ? '$name?' : name;

  String decode(String expr) =>
      nullable ? '$expr == null ? null : ${_decode(expr)}' : _decode(expr);

  String encode(String expr) {
    if (!nullable) return _encode(expr);
    final inner = _encode(expr);
    // A nullable field whose encoder is the identity needs no guard: a
    // scalar goes into the map as it is, null included.
    if (inner == expr) return expr;
    // Every other encoder here calls a method on the value, so `?.` is
    // both shorter and the only form that compiles -- a public field is
    // not promoted by an `== null` test, so `x == null ? null :
    // x.toJson()` is an error rather than a style choice.
    if (inner.startsWith('$expr.')) {
      return '$expr?${inner.substring(expr.length)}';
    }
    return '$expr == null ? null : ${_encode('$expr!')}';
  }

  DartType asNullable() => nullable
      ? this
      : DartType(name, nullable: true, decode: _decode, encode: _encode);

  static final dynamicType = DartType('dynamic', decode: (e) => e);
  static final intType = DartType('int', decode: (e) => '($e as num).toInt()');
  static final doubleType = DartType(
    'double',
    decode: (e) => '($e as num).toDouble()',
  );
  static final stringType = DartType('String', decode: (e) => '$e as String');
  static final boolType = DartType('bool', decode: (e) => '$e as bool');
}

/// One generated class: a named schema, or an inline object given a name.
class ModelClass {
  ModelClass(this.name, this.fields, {this.doc, this.signature});

  final String name;
  final List<ModelField> fields;
  final String? doc;

  /// The schema this was built from, so an identical inline object met twice
  /// reuses the first class rather than generating `XItem` and `XItem2`.
  final String? signature;
}

class ModelField {
  ModelField(this.jsonKey, this.dartName, this.type, {this.doc});

  final String jsonKey;
  final String dartName;
  final DartType type;
  final String? doc;
}

/// A `oneOf` of `$ref`s with a discriminator: one base class whose
/// `fromJson` dispatches on the discriminating property.
class UnionClass {
  UnionClass(this.name, this.discriminator, this.mapping, {this.doc});

  final String name;
  final String discriminator;

  /// Discriminator value -> subclass name.
  final Map<String, String> mapping;
  final String? doc;
}

class Operation {
  Operation({
    required this.id,
    required this.method,
    required this.path,
    required this.pathParams,
    required this.returnType,
    required this.hasBody,
    this.summary,
    this.description,
    this.tag,
  });

  final String id;
  final String method;
  final String path;
  final List<String> pathParams;

  /// null for an operation with no JSON success body.
  final DartType? returnType;
  final bool hasBody;
  final String? summary;
  final String? description;
  final String? tag;
}

// ---------------------------------------------------------------------------
// Generator
// ---------------------------------------------------------------------------

class Generator {
  Generator(this.doc);

  final Map<String, dynamic> doc;

  final List<ModelClass> classes = [];
  final List<UnionClass> unions = [];
  final List<Operation> operations = [];

  /// Class name -> the schema signature it was generated from.
  final Map<String, String> _signatures = {};

  /// Schema signature -> class name, for reuse.
  final Map<String, String> _bySignature = {};

  Map<String, dynamic> get _schemas =>
      (doc['components']?['schemas'] as Map<String, dynamic>?) ?? const {};

  void run() {
    // Reserve every named schema's name before anything is resolved.
    // Without this an inline object met while resolving an earlier schema
    // can be handed a name a later named schema also wants -- `Donation`'s
    // inline `batch` property took `DonationBatch`, and the real
    // `DonationBatch` schema then generated a second class with the same
    // name. `dart analyze` catches that, but only after the fact.
    for (final name in _schemas.keys) {
      _signatures[name] = 'reserved';
    }

    // Named schemas first, so an inline object that happens to match one
    // still gets its own name rather than silently aliasing it, and so the
    // declaration order in models.dart follows the document.
    for (final entry in _schemas.entries) {
      _resolve(
        entry.value as Map<String, dynamic>,
        entry.key,
        topLevelName: entry.key,
      );
    }

    final paths = (doc['paths'] as Map<String, dynamic>);
    for (final pathEntry in paths.entries) {
      final path = pathEntry.key;
      final methods = pathEntry.value as Map<String, dynamic>;
      for (final methodEntry in methods.entries) {
        final method = methodEntry.key.toUpperCase();
        if (!const ['GET', 'POST', 'PUT', 'DELETE', 'PATCH'].contains(method)) {
          continue;
        }
        operations.add(
          _operation(path, method, methodEntry.value as Map<String, dynamic>),
        );
      }
    }
    operations.sort((a, b) => a.id.compareTo(b.id));
  }

  Operation _operation(String path, String method, Map<String, dynamic> op) {
    final id = (op['operationId'] as String?) ?? _idFromPath(method, path);
    final params = (op['parameters'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>()
        .where((p) => p['in'] == 'path')
        .map((p) => p['name'] as String)
        .toList();

    // Path parameters the document forgot to declare: take them from the
    // template, so a `{id}` can never go out unsubstituted.
    for (final match in RegExp(r'\{([^}]+)\}').allMatches(path)) {
      final name = match.group(1)!;
      if (!params.contains(name)) params.add(name);
    }

    final responses = (op['responses'] as Map<String, dynamic>? ?? const {});
    Map<String, dynamic>? success;
    for (final code in const ['200', '201']) {
      final schema =
          responses[code]?['content']?['application/json']?['schema'];
      if (schema is Map<String, dynamic>) {
        success = schema;
        break;
      }
    }

    final returnType = success == null
        ? null
        : _resolve(success, '${_pascal(id)}Response', isResponseRoot: true);

    return Operation(
      id: id,
      method: method,
      path: path,
      pathParams: params,
      returnType: returnType,
      hasBody: method == 'POST' || method == 'PUT' || method == 'PATCH',
      summary: op['summary'] as String?,
      description: op['description'] as String?,
      tag: (op['tags'] as List<dynamic>?)?.firstOrNull as String?,
    );
  }

  String _idFromPath(String method, String path) {
    final parts = path
        .split('/')
        .where((p) => p.isNotEmpty)
        .map(
          (p) => p.startsWith('{')
              ? 'By${_pascal(p.substring(1, p.length - 1))}'
              : _pascal(p),
        )
        .join();
    return '${method.toLowerCase()}$parts';
  }

  // -------------------------------------------------------------------------
  // Schema -> DartType
  // -------------------------------------------------------------------------

  /// `nameHint` names the class if this schema turns out to need one.
  ///
  /// `topLevelName` is set only for the named schemas in `components`, which
  /// must keep their own name even if an identical shape was already seen.
  /// `isResponseRoot` lets an operation whose body is a bare array of
  /// objects name the element class after the operation.
  DartType _resolve(
    Map<String, dynamic> schema,
    String nameHint, {
    String? topLevelName,
    bool isResponseRoot = false,
  }) {
    // `$ref`
    final ref = schema[r'$ref'] as String?;
    if (ref != null) {
      final name = ref.split('/').last;
      return _modelRef(name);
    }

    // `oneOf`
    final oneOf = schema['oneOf'] as List<dynamic>?;
    if (oneOf != null) {
      final branches = oneOf.cast<Map<String, dynamic>>();
      final nulls = branches.where((b) => b['type'] == 'null').toList();
      final others = branches.where((b) => b['type'] != 'null').toList();
      if (others.length == 1) {
        final inner = _resolve(others.single, nameHint);
        return nulls.isEmpty ? inner : inner.asNullable();
      }
      // A discriminated union of named schemas.
      final discriminator = schema['discriminator'] as Map<String, dynamic>?;
      if (discriminator != null) {
        return _union(
          nameHint,
          discriminator,
          others,
          schema['description'] as String?,
          nullable: nulls.isNotEmpty,
        );
      }
      // Nothing else appears in this document; `dynamic` rather than a
      // wrong guess, and loud in the generated doc comment.
      return DartType.dynamicType;
    }

    final rawType = schema['type'];
    var nullable = false;
    String? type;
    if (rawType is List) {
      final types = rawType.cast<String>();
      nullable = types.contains('null');
      final rest = types.where((t) => t != 'null').toList();
      type = rest.length == 1 ? rest.single : null;
    } else if (rawType is String) {
      type = rawType;
    }

    DartType base;
    switch (type) {
      case 'integer':
        base = DartType.intType;
      case 'number':
        base = DartType.doubleType;
      case 'string':
        base = DartType.stringType;
      case 'boolean':
        base = DartType.boolType;
      case 'array':
        final items = schema['items'] as Map<String, dynamic>?;
        final elementHint = isResponseRoot ? nameHint : '${nameHint}Item';
        final element = items == null
            ? DartType.dynamicType
            : _resolve(items, elementHint);
        base = DartType(
          'List<${element.decl}>',
          decode: (e) =>
              '($e as List<dynamic>).map((e) => ${element.decode('e')}).toList()',
          encode: element.encode('e') == 'e'
              ? null
              : (e) => '$e.map((e) => ${element.encode('e')}).toList()',
        );
      case 'object':
      case null:
        base = _objectType(schema, nameHint, topLevelName: topLevelName);
      default:
        base = DartType.dynamicType;
    }

    return nullable ? base.asNullable() : base;
  }

  DartType _objectType(
    Map<String, dynamic> schema,
    String nameHint, {
    String? topLevelName,
  }) {
    final properties = schema['properties'] as Map<String, dynamic>?;
    final additional = schema['additionalProperties'];

    if (properties == null || properties.isEmpty) {
      if (additional is Map<String, dynamic>) {
        final value = _resolve(additional, '${nameHint}Value');
        return DartType(
          'Map<String, ${value.decl}>',
          decode: (e) =>
              '($e as Map<String, dynamic>).map((k, v) => MapEntry(k, ${value.decode('v')}))',
          encode: value.encode('v') == 'v'
              ? null
              : (e) => '$e.map((k, v) => MapEntry(k, ${value.encode('v')}))',
        );
      }
      // An object with nothing said about it. `Map<String, dynamic>` keeps
      // it usable without inventing a shape.
      return DartType(
        'Map<String, dynamic>',
        decode: (e) => '$e as Map<String, dynamic>',
      );
    }

    final signature = _canonical(schema);
    if (topLevelName == null) {
      final existing = _bySignature[signature];
      if (existing != null) return _modelRef(existing);
    }

    final name =
        topLevelName ??
        _uniqueName(_wellKnownName(schema) ?? _pascal(nameHint));
    // Reserve the name before resolving the fields, so a self-referential
    // schema does not recurse for ever.
    _signatures[name] = signature;
    _bySignature.putIfAbsent(signature, () => name);

    final required = (schema['required'] as List<dynamic>? ?? const [])
        .cast<String>();
    final fields = <ModelField>[];
    for (final entry in properties.entries) {
      final key = entry.key;
      final propSchema = entry.value as Map<String, dynamic>;
      var type = _resolve(propSchema, '$name${_pascal(key)}');
      if (!required.contains(key)) type = type.asNullable();
      fields.add(
        ModelField(key, _camel(key), type, doc: _fieldDoc(propSchema)),
      );
    }

    classes.add(
      ModelClass(
        name,
        fields,
        doc: schema['description'] as String?,
        signature: signature,
      ),
    );
    return _modelRef(name);
  }

  /// The only two class names this generator invents.
  ///
  /// Inline objects are normally named after where they appear, which is
  /// honest but reads badly once the same shape is shared: `{id, name}`
  /// occurs twelve times in the document, and the first hint to claim it
  /// gave every later use that hint's name -- a question's `tag` list came
  /// out as `List<QuestionDetailExamItem>`.
  ///
  /// The sharing itself is wanted and is not what is being worked around:
  /// it is what lets one function take a concept from a question or from one
  /// of its sub-questions, the way `groupLevelConcepts` does. Only the name
  /// is chosen here, and only for a shape that means one thing everywhere it
  /// appears: a row referred to by its id and its display name.
  String? _wellKnownName(Map<String, dynamic> schema) {
    final properties = (schema['properties'] as Map<String, dynamic>).keys
        .toSet();
    final required = (schema['required'] as List<dynamic>? ?? const [])
        .cast<String>()
        .toSet();
    if (properties.length != required.length) return null;

    bool isPlainString(String key) {
      final property = schema['properties'][key];
      return property is Map && property['type'] == 'string';
    }

    bool isPlainInt(String key) {
      final property = schema['properties'][key];
      return property is Map && property['type'] == 'integer';
    }

    if (properties.length == 2 &&
        properties.containsAll({'id', 'name'}) &&
        isPlainInt('id') &&
        isPlainString('name')) {
      return 'NamedRef';
    }
    if (properties.length == 3 &&
        properties.containsAll({'id', 'name', 'code'}) &&
        isPlainInt('id') &&
        isPlainString('name') &&
        isPlainString('code')) {
      return 'CodedRef';
    }
    return null;
  }

  String? _fieldDoc(Map<String, dynamic> schema) {
    final parts = <String>[];
    final description = schema['description'] as String?;
    if (description != null) parts.add(description);
    final constant = schema['const'];
    if (constant != null) parts.add('Always `$constant`.');
    final values = schema['enum'] as List<dynamic>?;
    if (values != null) {
      // Kept as the underlying type rather than promoted to a Dart enum: the
      // columns behind several of these are varchars, so a closed set here
      // would be a constraint the database does not hold. Same decision as
      // the zod schemas, which say `string` and list the values in prose.
      parts.add('One of: ${values.map((v) => '`$v`').join(', ')}.');
    }
    return parts.isEmpty ? null : parts.join('\n\n');
  }

  DartType _modelRef(String name) => DartType(
    name,
    decode: (e) => '$name.fromJson($e as Map<String, dynamic>)',
    encode: (e) => '$e.toJson()',
  );

  DartType _union(
    String nameHint,
    Map<String, dynamic> discriminator,
    List<Map<String, dynamic>> branches,
    String? description, {
    required bool nullable,
  }) {
    final property = discriminator['propertyName'] as String;
    final mapping = <String, String>{};
    final rawMapping = discriminator['mapping'] as Map<String, dynamic>?;
    if (rawMapping != null) {
      for (final entry in rawMapping.entries) {
        mapping[entry.key] = (entry.value as String).split('/').last;
      }
    } else {
      for (final branch in branches) {
        final name = (branch[r'$ref'] as String).split('/').last;
        mapping[name] = name;
      }
    }

    final name = _uniqueName(_pascal(nameHint));
    _signatures[name] = 'union:$name';
    unions.add(UnionClass(name, property, mapping, doc: description));

    final type = DartType(
      name,
      decode: (e) => '$name.fromJson($e as Map<String, dynamic>)',
      encode: (e) => '$e.toJson()',
    );
    return nullable ? type.asNullable() : type;
  }

  /// A schema's shape, with everything that is not shape removed.
  ///
  /// Two schemas that describe the same object must produce the same string
  /// here, or each gets its own class: `jsonEncode(schema)` was the first
  /// attempt and it gave six identical `NamedRef` classes, because the
  /// documents' `{id, name}` objects differ in property order and in whether
  /// a `description` happens to be attached. Those are differences in how
  /// the document was written, not in what the server sends.
  ///
  /// So: map keys sorted, `required` sorted, and the keys that annotate
  /// rather than constrain dropped. `enum`, `const` and `format` are *not*
  /// dropped -- each of them changes what a field can hold, so two schemas
  /// that differ there are different types and deserve different classes.
  ///
  /// The outermost `type` loses its `"null"`, and **only the outermost one**.
  /// `{id, name}` and a nullable `{id, name}` are the same class -- whether a
  /// field may be absent belongs to the field, and the class does not change
  /// -- but a property that may be null is a different property, so erasing
  /// `"null"` all the way down would merge two classes that differ in which
  /// of their fields are nullable. That is the one place where this function
  /// being too eager would produce wrong code rather than extra code.
  String _canonical(Object? node) {
    const annotations = {
      'description',
      'title',
      'example',
      'examples',
      'deprecated',
      'readOnly',
      'writeOnly',
      'default',
    };
    Object? strip(Object? value) {
      if (value is Map) {
        final out = <String, Object?>{};
        for (final key in value.keys.cast<String>().toList()..sort()) {
          if (annotations.contains(key)) continue;
          final child = value[key];
          // `required: ['id', 'name']` and `required: ['name', 'id']` say
          // the same thing.
          out[key] = key == 'required' && child is List
              ? (child.cast<String>().toList()..sort())
              : strip(child);
        }
        return out;
      }
      if (value is List) return value.map(strip).toList();
      return value;
    }

    final stripped = strip(node);
    if (stripped is Map<String, Object?>) {
      final type = stripped['type'];
      if (type is List) {
        final kinds = type.where((kind) => kind != 'null').toList();
        stripped['type'] = kinds.length == 1 ? kinds.single : kinds;
      }
    }
    return jsonEncode(stripped);
  }

  String _uniqueName(String base) {
    if (!_signatures.containsKey(base)) return base;
    var i = 2;
    while (_signatures.containsKey('$base$i')) {
      i++;
    }
    return '$base$i';
  }

  // -------------------------------------------------------------------------
  // Rendering
  // -------------------------------------------------------------------------

  String renderModels() {
    final out = StringBuffer();
    out.writeln(_header('The response shapes, one class per schema.'));
    out.writeln('''
// Every class here is immutable and decodes with `fromJson`. `toJson` is
// generated too, and is not there for sending: it is what lets a screen
// store a decoded response and read it back -- the practice draft keeps a
// list of `QuestionDetail` across restarts that way.
//
// A field the document does not list in `required` is nullable. A field
// whose type is `["x", "null"]` is nullable for the other reason: the
// server sends it and its value may be null.
''');

    for (final union in unions) {
      out.writeln(_renderUnion(union));
    }
    for (final model in classes) {
      out.writeln(_renderClass(model));
    }
    return out.toString();
  }

  String _renderUnion(UnionClass union) {
    final out = StringBuffer();
    if (union.doc != null) out.writeln(_docComment(union.doc!));
    out.writeln('''
/// Discriminated on `${union.discriminator}`:
/// ${union.mapping.entries.map((e) => '`${e.key}` -> [${e.value}]').join(', ')}.
///
/// An unrecognised value throws rather than being dropped: a plan this
/// client cannot render is a deploy that has to be noticed, not a card to
/// leave out of the list silently.
sealed class ${union.name} {
  const ${union.name}();

  factory ${union.name}.fromJson(Map<String, dynamic> json) {
    switch (json['${union.discriminator}']) {''');
    for (final entry in union.mapping.entries) {
      out.writeln("      case '${entry.key}':");
      out.writeln('        return ${entry.value}.fromJson(json);');
    }
    out.writeln('''      default:
        throw FormatException(
          'Unknown ${union.name}.${union.discriminator}: \${json['${union.discriminator}']}',
        );
    }
  }

  Map<String, dynamic> toJson();
}
''');
    return out.toString();
  }

  String _renderClass(ModelClass model) {
    final isUnionMember = unions.any(
      (u) => u.mapping.containsValue(model.name),
    );
    final union = isUnionMember
        ? unions.firstWhere((u) => u.mapping.containsValue(model.name))
        : null;

    final out = StringBuffer();
    if (model.doc != null) out.writeln(_docComment(model.doc!));
    out.writeln(
      'class ${model.name}${union == null ? '' : ' extends ${union.name}'} {',
    );

    // Constructor
    out.writeln('  const ${model.name}({');
    for (final field in model.fields) {
      final required = field.type.nullable ? '' : 'required ';
      out.writeln('    ${required}this.${field.dartName},');
    }
    out.writeln('  });');
    out.writeln();

    // Fields
    for (final field in model.fields) {
      if (field.doc != null) out.writeln(_docComment(field.doc!, indent: '  '));
      out.writeln('  final ${field.type.decl} ${field.dartName};');
    }
    out.writeln();

    // fromJson
    out.writeln(
      '  factory ${model.name}.fromJson(Map<String, dynamic> json) => ${model.name}(',
    );
    for (final field in model.fields) {
      out.writeln(
        "        ${field.dartName}: ${field.type.decode("json['${field.jsonKey}']")},",
      );
    }
    out.writeln('      );');
    out.writeln();

    // toJson
    out.writeln(
      '  ${union == null ? '' : '@override\n  '}Map<String, dynamic> toJson() => {',
    );
    for (final field in model.fields) {
      out.writeln(
        "        '${field.jsonKey}': ${field.type.encode(field.dartName)},",
      );
    }
    out.writeln('      };');
    out.writeln('}');
    return out.toString();
  }

  String renderApi() {
    final out = StringBuffer();
    out.writeln(_header('One method per operation in the document.'));
    out.writeln('''
import '../api_client.dart';
import 'models.dart';

/// The whole described API surface.
///
/// Every method's return type comes from the document, so a response shape
/// cannot disagree with what the server sends without the server having
/// been changed first and `dart run tool/openapi_gen.dart` re-run.
///
/// `query` and `body` are untyped here because the document describes
/// responses only -- see the header of `tool/openapi_gen.dart`. Build them
/// with the helpers in `lib/api/requests.dart` rather than writing maps at
/// the call site.
///
/// The admin operations are generated along with the rest: the document is
/// the contract and filtering it would put a second, shorter list of
/// endpoints in this repo. The app has no admin screens, so nothing calls
/// them, and Dart's AOT compiler drops the methods no one reaches.
class CastorApi {
  const CastorApi(this._client);

  final ApiClient _client;
''');

    for (final op in operations) {
      out.writeln(_renderOperation(op));
    }
    out.writeln('}');
    return out.toString();
  }

  String _renderOperation(Operation op) {
    final out = StringBuffer();
    final docParts = <String>[];
    if (op.summary != null) docParts.add(op.summary!);
    if (op.description != null) docParts.add(op.description!);
    docParts.add('`${op.method} ${op.path}`');
    out.writeln(_docComment(docParts.join('\n\n'), indent: '  '));

    final args = <String>[
      for (final param in op.pathParams) 'required Object ${_camel(param)}',
      'Map<String, Object?>? query',
      if (op.hasBody) 'Object? body',
    ];
    final returns = op.returnType?.decl ?? 'void';
    out.writeln('  Future<$returns> ${_camel(op.id)}({');
    for (final arg in args) {
      out.writeln('    $arg,');
    }
    out.writeln('  }) async {');

    // Path interpolation. Encoded, because an id reaches here as an Object.
    var template = op.path;
    for (final param in op.pathParams) {
      template = template.replaceAll(
        '{$param}',
        '\${_client.segment(${_camel(param)})}',
      );
    }
    final call =
        "_client.send('${op.method}', '$template', query: query${op.hasBody ? ', body: body' : ''})";

    if (op.returnType == null) {
      out.writeln('    await $call;');
    } else {
      out.writeln('    final json = await $call;');
      out.writeln('    return ${op.returnType!.decode('json')};');
    }
    out.writeln('  }');
    return out.toString();
  }

  String _header(String what) =>
      '''
// GENERATED by tool/openapi_gen.dart from ../backend_new/openapi.json.
// Do not edit: run `dart run tool/openapi_gen.dart` instead.
//
// $what
''';
}

String renderContract({
  required String appVersion,
  required Map<String, dynamic> doc,
}) {
  final info = doc['info'] as Map<String, dynamic>;
  return '''
// GENERATED by tool/openapi_gen.dart. Do not edit.

/// The release version, from the monorepo root's `package.json`.
///
/// Sent as `x-api-version` on every request, the way `webapp/lib/api.ts`
/// sends it: `src/middleware/requestLogger.ts` writes it into every log
/// line, which is how a user's report gets tied to a build. There is one
/// version number for the whole release and it lives in that one file --
/// so this is generated from it rather than typed again here.
///
/// `mobile/pubspec.yaml` still carries a `version:` because the app stores
/// need one. `test/contract_test.dart` asserts the two agree, so the day
/// they drift is a failing test rather than a log line naming the wrong
/// build.
const String kAppVersion = '$appVersion';

/// The `info.version` of the document this client was generated from.
const String kOpenApiDocVersion = '${info['version']}';

/// What the document calls itself, for a diagnostics screen.
const String kOpenApiDocTitle = '${(info['title'] as String?)?.replaceAll("'", r"\'") ?? ''}';
''';
}

// ---------------------------------------------------------------------------
// Text helpers
// ---------------------------------------------------------------------------

String _docComment(String text, {String indent = ''}) {
  final lines = <String>[];
  for (final paragraph in text.trim().split('\n')) {
    if (paragraph.trim().isEmpty) {
      lines.add('');
      continue;
    }
    lines.addAll(_wrap(paragraph.trim(), 74 - indent.length));
  }
  return lines
      .map((l) => l.isEmpty ? '$indent///' : '$indent/// $l')
      .join('\n');
}

List<String> _wrap(String text, int width) {
  final words = text.split(RegExp(r'\s+'));
  final lines = <String>[];
  var current = StringBuffer();
  for (final word in words) {
    if (current.isEmpty) {
      current.write(word);
    } else if (current.length + 1 + word.length <= width) {
      current.write(' $word');
    } else {
      lines.add(current.toString());
      current = StringBuffer(word);
    }
  }
  if (current.isNotEmpty) lines.add(current.toString());
  return lines;
}

final _wordBoundary = RegExp(r'[^A-Za-z0-9]+');

String _pascal(String input) {
  final parts = input
      .split(_wordBoundary)
      .where((p) => p.isNotEmpty)
      .map((p) => p[0].toUpperCase() + p.substring(1));
  final joined = parts.join();
  return joined.isEmpty ? 'Unnamed' : joined;
}

String _camel(String input) {
  final pascal = _pascal(input);
  var name = pascal[0].toLowerCase() + pascal.substring(1);
  if (_dartKeywords.contains(name)) name = '${name}_';
  return name;
}

const _dartKeywords = {
  'abstract',
  'as',
  'assert',
  'async',
  'await',
  'break',
  'case',
  'catch',
  'class',
  'const',
  'continue',
  'covariant',
  'default',
  'deferred',
  'do',
  'dynamic',
  'else',
  'enum',
  'export',
  'extends',
  'extension',
  'external',
  'factory',
  'false',
  'final',
  'finally',
  'for',
  'function',
  'get',
  'hide',
  'if',
  'implements',
  'import',
  'in',
  'interface',
  'is',
  'late',
  'library',
  'mixin',
  'new',
  'null',
  'on',
  'operator',
  'part',
  'required',
  'rethrow',
  'return',
  'set',
  'show',
  'static',
  'super',
  'switch',
  'sync',
  'this',
  'throw',
  'true',
  'try',
  'typedef',
  'var',
  'void',
  'while',
  'with',
  'yield',
};

extension _FirstOrNull<T> on List<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
