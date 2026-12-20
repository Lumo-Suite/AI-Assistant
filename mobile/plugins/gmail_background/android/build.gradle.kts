plugins {
    id("com.android.library")
}

android {
    namespace = "com.lumosuite.gmail_background"
    compileSdk = 37
    defaultConfig {
        minSdk = 26
    }
}

dependencies {
    implementation("com.google.android.gms:play-services-auth:21.6.0")
}
