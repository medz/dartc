package dev.dartc.app;

import android.app.Activity;
import android.app.Instrumentation;
import android.os.Bundle;

/** Calls Dart in the process of the app, and tells whoever started it. */
public final class Main extends Instrumentation {
  static {
    System.loadLibrary("bridge");
  }

  static native String describe();

  static native long triple(long n);

  /** Lets Dart call {@link #host} through C. */
  static native long relay(long n);

  static long host(long n) {
    return triple(n) * 100;
  }

  @Override
  public void onCreate(Bundle arguments) {
    start();
  }

  @Override
  public void onStart() {
    Bundle result = new Bundle();
    result.putString("told", describe() + " " + relay(3));
    finish(Activity.RESULT_OK, result);
  }
}
