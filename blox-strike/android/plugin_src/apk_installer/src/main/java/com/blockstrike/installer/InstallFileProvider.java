package com.blockstrike.installer;

/**
 * Own FileProvider subclass. Godot also declares androidx.core.content.FileProvider,
 * and two providers with the same class name fail the manifest merge.
 */
public class InstallFileProvider extends androidx.core.content.FileProvider {
}
