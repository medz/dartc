import 'package:mustache_template/mustache_template.dart';

const _source = '''
<h1>{{title}}</h1>
{{#people}}
<li class="{{#admin}}admin{{/admin}}{{^admin}}user{{/admin}}">{{name}} {{{raw}}} {{#upper}}{{name}}{{/upper}}
{{#tags}}<b>{{.}}</b>{{/tags}}</li>
{{/people}}
{{^people}}none{{/people}}
{{> footer}}
''';

void main() {
  final footer = Template('<p>{{title}} &copy; {{year}}</p>\n', name: 'footer');
  final template = Template(
    _source,
    name: 'page',
    partialResolver: (_) => footer,
  );
  Object? data(int n) => {
    'title': 'A & B <$n>',
    'year': 2000 + n % 30,
    'upper': (LambdaContext context) => context.renderString().toUpperCase(),
    'people': [
      for (var i = 0; i < 200; i++)
        {
          'name': 'Person "$i" & co',
          'raw': '<i>$i</i>',
          'admin': i % 3 == 0,
          'tags': ['x$i', 'y'],
        },
    ],
  };
  var length = 0;
  for (var n = 0; n < 300; n++) {
    length += template.renderString(data(n)).length;
  }
  print(length);
  print(template.renderString(data(1)).substring(0, 400));
  try {
    Template('{{#a}}{{/b}}');
  } on TemplateException catch (e) {
    print(e);
  }
}
