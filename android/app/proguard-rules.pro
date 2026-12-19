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
