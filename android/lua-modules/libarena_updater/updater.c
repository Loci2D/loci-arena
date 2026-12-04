#include <jni.h>
#include <lua.h>
#include <SDL_system.h>

static int call_updater(lua_State *L, const char *method)
{
    JNIEnv *env = SDL_AndroidGetJNIEnv();
    if (env == NULL)
        return 0;
    if ((*env)->PushLocalFrame(env, 12) < 0) {
        (*env)->ExceptionClear(env);
        return 0;
    }

    int results = 0;
    jobject activity = SDL_AndroidGetActivity();
    if (activity == NULL)
        goto done;
    // Native SDL threads need the Activity's class loader to resolve game classes.
    jclass activity_type = (*env)->GetObjectClass(env, activity);
    jmethodID get_loader = (*env)->GetMethodID(env, activity_type, "getClassLoader",
                                               "()Ljava/lang/ClassLoader;");
    if (get_loader == NULL)
        goto done;
    jobject loader = (*env)->CallObjectMethod(env, activity, get_loader);
    if (loader == NULL)
        goto done;
    jclass loader_type = (*env)->GetObjectClass(env, loader);
    jmethodID load_class = (*env)->GetMethodID(env, loader_type, "loadClass",
                                               "(Ljava/lang/String;)Ljava/lang/Class;");
    if (load_class == NULL)
        goto done;
    jstring class_name = (*env)->NewStringUTF(env, "org.loci2d.arena.update.ApkUpdater");
    if (class_name == NULL)
        goto done;
    jclass updater = (*env)->CallObjectMethod(env, loader, load_class, class_name);
    if (updater == NULL)
        goto done;
    jmethodID function = (*env)->GetStaticMethodID(env, updater, method,
                                                   "(Landroid/app/Activity;)Ljava/lang/String;");
    if (function == NULL)
        goto done;
    jstring value = (*env)->CallStaticObjectMethod(env, updater, function, activity);
    if (value != NULL && !(*env)->ExceptionCheck(env)) {
        const char *text = (*env)->GetStringUTFChars(env, value, NULL);
        if (text != NULL) {
            lua_pushstring(L, text);
            (*env)->ReleaseStringUTFChars(env, value, text);
            results = 1;
        }
    }

done:
    if ((*env)->ExceptionCheck(env))
        (*env)->ExceptionClear(env);
    (*env)->PopLocalFrame(env, NULL);
    return results;
}

static int version(lua_State *L) { return call_updater(L, "version"); }
static int start(lua_State *L) { return call_updater(L, "start"); }
static int poll(lua_State *L) { return call_updater(L, "poll"); }

int luaopen_arena_updater(lua_State *L)
{
    lua_newtable(L);
    lua_pushcfunction(L, version);
    lua_setfield(L, -2, "version");
    lua_pushcfunction(L, start);
    lua_setfield(L, -2, "start");
    lua_pushcfunction(L, poll);
    lua_setfield(L, -2, "poll");
    return 1;
}
