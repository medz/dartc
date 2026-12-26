import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';
import 'package:xml/xpath.dart';

void main() {
  final builder = XmlBuilder()..processing('xml', 'version="1.0"');
  builder.element(
    'shop',
    nest: () {
      for (var i = 0; i < 4000; i++) {
        builder.element(
          'book',
          attributes: {'id': '$i', 'lang': i.isEven ? 'en' : 'de'},
          nest: () {
            builder.element('title', nest: 'Book <$i> & more');
            builder.element('price', nest: i * 1.25);
          },
        );
      }
    },
  );
  final text = builder.buildDocument().toXmlString(pretty: true);
  print(text.length);
  final document = XmlDocument.parse(text);
  print(
    document
        .findAllElements('price')
        .map((e) => double.parse(e.innerText))
        .reduce((a, b) => a + b),
  );
  print(document.xpath('/shop/book[@id="17"]/title/text()').join());
  print(parseEvents(text).whereType<XmlStartElementEvent>().length);
  try {
    XmlDocument.parse('<a><b></a>');
  } on XmlException catch (e) {
    print(e);
  }
  final page = html.parse(
    '<!doctype html><title>x</title><table><tr><td>1<td>2${'<p class=a>one<b>two</p>three' * 2000}</table>&eacute;&amp;',
  );
  print(page.outerHtml.length);
  print(page.querySelectorAll('p.a > b').length);
  print(page.body!.text.length);
}
