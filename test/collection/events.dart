import '../crossing/ownership.dart' show respond;

final class Item(final int id);

final class Token(int initial) {
  int code = initial;
}

void report(Token token) {
  // Zero callbacks is valid. Any callback must see the completed event,
  // a token still attached at loss of reachability and no earlier delivery.
  if (token.code == 21) {
    token.code = -1;
    return;
  }
  print(token.code);
}

void observe(Finalizer<Token> events, Item key, Token ticket) {
  final item = Item(3);
  events.attach(item, Token(11), detach: key);
  events.attach(item, ticket, detach: item);
  events.attach(item, Token(12), detach: key);
  events.detach(key);
}

void main(List<String> args) {
  final events = Finalizer<Token>(report);
  final key = Item(7);
  final ticket = Token(20);
  observe(events, key, ticket);
  final live = Item(5);
  events.attach(live, Token(13), detach: key);
  final result = respond(args.length == 1 ? 60000000 : 6);
  events.detach(key);
  ticket.code = ticket.code + 1;
  print(key.id + live.id + result);
}
