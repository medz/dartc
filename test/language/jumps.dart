/// Leaves loops and labeled statements through break, continue, return and
/// exceptions. Each function prints one line for the bound `n`.
final class Node(final int value, final Node? next);

/// The test reads the binding that the body last wrote.
int collatz(int n) {
  var steps = 0;
  while (n > 1) {
    n = n % 2 == 0 ? n ~/ 2 : 3 * n + 1;
    steps++;
  }
  return steps;
}

/// Only the break completes a loop on `true`.
int firstSquareOver(int limit) {
  var i = 0;
  while (true) {
    i++;
    if (i * i > limit) break;
  }
  return i;
}

/// A loop on `true` without a break does not complete normally, so the
/// function cannot reach its end.
int firstStepOver(int limit) {
  var i = 0;
  while ((true)) {
    i += 3;
    if (i > limit) return i;
  }
}

/// A condition of boolean literals that is true never fails either.
int firstCubeOver(int limit) {
  var i = 0;
  do {
    i++;
    if (i * i * i > limit) return i;
  } while (!false && (false || true));
}

/// A continue in a do statement still evaluates the condition.
int skipThirds(int n) {
  var sum = 0, i = 0;
  do {
    i++;
    if (i % 3 == 0) continue;
    sum += i;
  } while (i < n);
  return sum;
}

/// The body runs once before a false condition.
int once(int n) {
  var runs = 0;
  do {
    runs += n;
  } while (runs < 0);
  return runs;
}

/// A labeled continue runs the outer update. A labeled break skips it.
int triangle(int n) {
  var count = 0;
  outer:
  for (var i = 0; i < n; i++) {
    for (var j = 0; j < n; j++) {
      if (j > i) continue outer;
      if (i + j > n) break outer;
      count += i * j + 1;
    }
  }
  return count;
}

/// A break leaves a labeled block that is not a loop.
int doubled(int n) {
  var r = 1;
  found:
  {
    if (n < 0) break found;
    r = n * 2;
  }
  return r;
}

/// Jumps cross a do statement nested in a while statement.
int search(int n) {
  var hits = 0, i = 0;
  scan:
  while (i < n) {
    i++;
    var j = 0;
    do {
      j++;
      if (j == 5) continue scan;
      if (i * j == 42) break scan;
      hits++;
    } while (j < i);
  }
  return hits * 1000 + i;
}

/// A for statement without a condition completes only through its break.
int sumBelow(int n) {
  var s = 0;
  for (var i = 0; ; i++) {
    if (i >= n) break;
    s += i;
  }
  return s;
}

/// The walk stops at the first matching value.
int walk(Node? node, int stop) {
  var sum = 0;
  while (node != null) {
    if (node.value == stop) break;
    sum += node.value;
    node = node.next;
  }
  return sum + (node == null ? 0 : 1000);
}

int check(int n) {
  if (n > 100) throw n;
  return n;
}

/// A handler leaves the loop with a break. Its writes reach the exit.
int guarded(int n) {
  var total = 0, i = 0;
  while (i < n) {
    i++;
    try {
      total += check(i * 10);
    } on int {
      total += 7;
      break;
    }
  }
  return total * 100 + i;
}

/// An exception from the condition leaves the loop and the function.
int failing(int n) {
  var i = 0;
  try {
    do {
      i++;
    } while (check(i * 9) < n);
  } on int {
    return 0 - i;
  }
  return i;
}

/// The right operand of the condition writes only when it runs.
int shorted(int n) {
  var i = 0, j = 0;
  while (i < n && (j += 2) < 2 * n - 3) {
    i++;
  }
  return i * 100 + j;
}

void main(List<String> arguments) {
  final n = int.parse(arguments[0]);
  Node? head;
  for (var i = 1; i <= n; i++) {
    head = Node(i, head);
  }
  print(collatz(n));
  print(firstSquareOver(n));
  print(firstStepOver(n));
  print(skipThirds(n));
  print(once(n));
  print(triangle(n));
  print(doubled(n));
  print(doubled(0 - n));
  print(search(n));
  print(sumBelow(n));
  print(walk(head, 3));
  print(walk(head, 0));
  print(guarded(n));
  print(failing(n));
  print(failing(1000));
  print(shorted(n));
  print(firstCubeOver(n));
}
