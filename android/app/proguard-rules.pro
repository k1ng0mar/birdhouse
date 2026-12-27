# Room instantiates its generated *_Impl classes reflectively (no-arg
# constructor), so R8 must keep the members, not just the class shape.
# The stock rule is "-keep class * extends androidx.room.RoomDatabase"
# with no body, which leaves WorkDatabase_Impl's constructor shakeable and
# crashes startup with "Failed to create an instance of WorkDatabase".
-keep class * extends androidx.room.RoomDatabase { *; }

# WorkManager boots from androidx.startup before any Dart runs, so nothing
# in the app references its initializer from code.
-keep class androidx.startup.** { *; }
-keep class androidx.work.impl.** { *; }

# WorkManager 2.7-2.9 under R8 full mode: input mergers are built reflectively
# from the class name stored in the WorkSpec, and the Glance worker needs one
# before it can run. With the constructor stripped the widget never composes
# and stays on Glance's loading layout on release builds only.
-keep class * extends androidx.work.InputMerger { <init>(); }

# Jetpack Glance (the home-screen widgets) is Jetpack Compose. Flutter's
# release R8 sees the widget receivers only through the manifest, so it
# strips the Compose runtime they call reflectively: every widget then
# stays on Glance's default loading layout forever. Keep the runtime,
# the Glance appwidget layer, and their generated composables.
-keep class androidx.compose.runtime.** { *; }
-keep class androidx.compose.ui.** { *; }
-keep class androidx.glance.** { *; }
-keep class androidx.lifecycle.** { *; }
-keepclassmembers class androidx.compose.** { *; }
-keepattributes *Annotation*, RuntimeVisibleAnnotations, RuntimeVisibleParameterAnnotations
-keep class es.antonborri.home_widget.** { *; }
