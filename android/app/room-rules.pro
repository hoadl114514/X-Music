# NIM discovers extension services and observer types by name.
-keepattributes Signature,InnerClasses,EnclosingMethod,*Annotation*
-keep class com.netease.nimlib.** { *; }
-keep interface com.netease.nimlib.** { *; }

# Compile-time annotations absent from the NIM runtime artifacts.
-dontwarn com.netease.nimlib.aop.annotation.CostTime
-dontwarn com.netease.nimlib.apt.annotation.NIMService

# NIM's optional SQLCipher backend is not configured by MusicApplication.
-dontwarn net.zetetic.database.DatabaseErrorHandler
-dontwarn net.zetetic.database.DefaultDatabaseErrorHandler
-dontwarn net.zetetic.database.sqlcipher.SQLiteConnection
-dontwarn net.zetetic.database.sqlcipher.SQLiteDatabase$CursorFactory
-dontwarn net.zetetic.database.sqlcipher.SQLiteDatabase
-dontwarn net.zetetic.database.sqlcipher.SQLiteDatabaseHook

# OkHttp uses Android's built-in TLS provider on this platform.
-dontwarn org.bouncycastle.jsse.BCSSLParameters
-dontwarn org.bouncycastle.jsse.BCSSLSocket
-dontwarn org.bouncycastle.jsse.provider.BouncyCastleJsseProvider
-dontwarn org.conscrypt.Conscrypt$Version
-dontwarn org.conscrypt.Conscrypt
-dontwarn org.conscrypt.ConscryptHostnameVerifier
-dontwarn org.openjsse.javax.net.ssl.SSLParameters
-dontwarn org.openjsse.javax.net.ssl.SSLSocket
-dontwarn org.openjsse.net.ssl.OpenJSSE
