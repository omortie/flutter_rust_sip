package dev.omortie.flutterrustsip;

import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;

/** Supplies the process Java VM to PJSIP before its Android UUID backend runs. */
public final class FlutterRustSipPlugin implements FlutterPlugin {
  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    System.loadLibrary("flutter_rust_sip");
    if (!initializeNative()) {
      throw new IllegalStateException("Could not initialize the PJSIP Java VM");
    }
  }

  private static native boolean initializeNative();

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    // The VM belongs to the process and remains valid after an engine detaches.
  }
}
