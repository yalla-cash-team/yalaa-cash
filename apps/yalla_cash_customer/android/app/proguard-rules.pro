# Release shrinking (R8) rules for the Customer app. Flutter adds this file to
# the release build automatically.

# WorkManager (used by nearby-store notifications) brings Room 2.6.1, whose own
# rule keeps the generated database classes but not their no-argument
# constructor. R8 full mode then removes it, and WorkManager's startup
# initializer crashes the app before it opens:
#   NoSuchMethodException: androidx.work.impl.WorkDatabase_Impl.<init> []
# Room 2.7+ ships this exact rule.
-keep class * extends androidx.room.RoomDatabase { <init>(); }
