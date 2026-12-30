package com.pablopunk.drain;

import android.content.Context;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;
import com.google.android.material.R;
import com.google.android.material.bottomsheet.BottomSheetDialog;
import com.google.android.material.button.MaterialButton;
import com.google.android.material.dialog.MaterialAlertDialogBuilder;
import com.google.android.material.textfield.TextInputEditText;
import com.google.android.material.textfield.TextInputLayout;
import java.util.function.IntConsumer;
import org.json.JSONArray;
import org.json.JSONObject;

/** Menus and forms, from the bottom. */
final class Sheets {
    static void menu(Context context, String title, String[] options, IntConsumer picked) {
        BottomSheetDialog sheet = new BottomSheetDialog(context);
        LinearLayout all = Kit.column(context);
        all.setPadding(0, Kit.dp(context, 16), 0, Kit.dp(context, 16));
        if (!title.isEmpty()) {
            TextView head = Kit.text(context, R.style.TextAppearance_Material3_BodyMedium, R.attr.colorOnSurfaceVariant);
            head.setText(title);
            head.setPadding(Kit.dp(context, 24), Kit.dp(context, 8), Kit.dp(context, 24), Kit.dp(context, 8));
            all.addView(head);
        }
        for (int i = 0; i < options.length; i++) {
            boolean gone = options[i].equals("Sign out") || options[i].equals("Remove") || options[i].startsWith("Disconnect");
            TextView line = Kit.text(context, R.style.TextAppearance_Material3_BodyLarge,
                    gone ? R.attr.colorError : R.attr.colorOnSurface);
            line.setText(options[i]);
            line.setGravity(Gravity.CENTER_VERTICAL);
            line.setPadding(Kit.dp(context, 24), 0, Kit.dp(context, 24), 0);
            line.setBackgroundResource(Kit.selectable(context));
            int at = i;
            line.setOnClickListener(v -> {
                sheet.dismiss();
                picked.accept(at);
            });
            all.addView(line, Kit.row(Kit.MATCH, Kit.dp(context, 56)));
        }
        sheet.setContentView(all);
        sheet.show();
    }

    /** One of Blood's `Sheet`s; moving accounts, either way, is asked in a dialog. */
    static void ask(Context context, JSONObject ask) {
        String id = ask.optString("id"), title = ask.optString("title");
        JSONArray all = ask.optJSONArray("options");
        String[] options = new String[all == null ? 0 : all.length()];
        for (int i = 0; i < options.length; i++) options[i] = all.optString(i);
        if (!id.equals("transfer") && !id.equals("move")) {
            menu(context, title, options, i -> Platform.tell(Platform.IN_SHEET, id + "\n" + i));
            return;
        }
        new MaterialAlertDialogBuilder(context).setMessage(title)
                .setPositiveButton(options[0], (d, w) -> Platform.tell(Platform.IN_SHEET, id + "\n0"))
                // What was scanned is forgotten, and no codes are shown.
                .setNegativeButton("Cancel", (d, w) -> Platform.tell(Platform.IN_SHEET, id + "\n999"))
                .setOnCancelListener(d -> Platform.tell(Platform.IN_SHEET, id + "\n999"))
                .show();
    }

    static void form(Context context, JSONObject ask) {
        String id = ask.optString("id");
        BottomSheetDialog sheet = new BottomSheetDialog(context);
        LinearLayout all = Kit.column(context);
        all.setPadding(Kit.dp(context, 24), Kit.dp(context, 24), Kit.dp(context, 24), Kit.dp(context, 16));
        TextView head = Kit.text(context, R.style.TextAppearance_Material3_TitleLarge, R.attr.colorOnSurface);
        head.setText(ask.optString("title"));
        all.addView(head);
        JSONArray names = ask.optJSONArray("names"), values = ask.optJSONArray("values");
        TextInputEditText[] fields = new TextInputEditText[names == null ? 0 : names.length()];
        for (int i = 0; i < fields.length; i++) {
            TextInputLayout box = new TextInputLayout(context, null, R.attr.textInputOutlinedStyle);
            box.setHint(names.optString(i));
            fields[i] = new TextInputEditText(box.getContext());
            fields[i].setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
            fields[i].setText(values == null ? "" : values.optString(i));
            box.addView(fields[i]);
            LinearLayout.LayoutParams below = Kit.row(Kit.MATCH, Kit.WRAP);
            below.topMargin = Kit.dp(context, 12);
            all.addView(box, below);
        }
        MaterialButton save = new MaterialButton(context);
        save.setText("Save");
        save.setOnClickListener(v -> {
            StringBuilder reply = new StringBuilder(id);
            for (TextInputEditText field : fields)
                reply.append('\n').append(String.valueOf(field.getText()).replace('\n', ' '));
            sheet.dismiss();
            Platform.tell(Platform.IN_PROMPT, reply.toString());
        });
        LinearLayout.LayoutParams end = Kit.row(Kit.WRAP, Kit.WRAP);
        end.gravity = Gravity.END;
        end.topMargin = Kit.dp(context, 12);
        all.addView(save, end);
        sheet.setContentView(all);
        sheet.getBehavior().setState(com.google.android.material.bottomsheet.BottomSheetBehavior.STATE_EXPANDED);
        sheet.show();
        if (fields.length > 0) fields[0].requestFocus();
    }
}
