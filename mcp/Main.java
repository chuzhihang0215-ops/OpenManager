package lol.om.sample;
public class Main extends android.app.Activity {
    @Override protected void onCreate(android.os.Bundle b) {
        super.onCreate(b);
        android.util.Log.i("OmSample", greeting() + " / " + getString(getResources().getIdentifier("hello", "string", getPackageName())));
        try (java.io.FileWriter w = new java.io.FileWriter(new java.io.File(getFilesDir(), "om_sample.txt"))) { w.write(greeting()); } catch (java.io.IOException e) { }
        getSharedPreferences("p", 0).edit().putString("k", "v").commit();
    }
    static String greeting() { return "code says hello"; }
}
