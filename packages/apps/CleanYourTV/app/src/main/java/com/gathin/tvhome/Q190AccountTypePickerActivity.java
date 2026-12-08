package com.gathin.tvhome;

import android.accounts.AccountManager;
import android.accounts.AuthenticatorDescription;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Bundle;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Q190 TV OS v1.4 Android TV Account Type Picker Bridge.
 *
 * Answers AOSP TvSettings' implicit intent "com.google.android.gms.common.account.CHOOSE_ACCOUNT_TYPE"
 * so Android TV's "Konten & Anmeldung -> Konto hinzufuegen" works seamlessly with native x86_64
 * Google Play Services (PrebuiltGmsCore, 0 SIGILL on Celeron 1017U without AES-NI/AVX).
 */
public class Q190AccountTypePickerActivity extends Activity {

    private static final String EXTRA_ALLOWABLE_ACCOUNT_TYPES = "allowableAccountTypes";

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        String[] allowedArr = getIntent() != null
                ? getIntent().getStringArrayExtra(EXTRA_ALLOWABLE_ACCOUNT_TYPES)
                : null;
        Set<String> allowed = (allowedArr != null && allowedArr.length > 0)
                ? new HashSet<>(Arrays.asList(allowedArr))
                : null;

        AccountManager am = AccountManager.get(this);
        AuthenticatorDescription[] descs = am != null ? am.getAuthenticatorTypes() : new AuthenticatorDescription[0];

        List<String> types = new ArrayList<>();
        List<String> labels = new ArrayList<>();
        PackageManager pm = getPackageManager();

        for (AuthenticatorDescription d : descs) {
            if (d == null || d.type == null) continue;
            if (allowed != null && !allowed.contains(d.type)) continue;
            if (types.contains(d.type)) continue;
            types.add(d.type);
            String label = d.type;
            if ("com.google".equals(d.type)) {
                label = "Google";
            } else if (d.labelId != 0 && d.packageName != null) {
                try {
                    CharSequence cs = pm.getText(d.packageName, d.labelId, null);
                    if (cs != null && cs.length() > 0) label = cs.toString();
                } catch (Exception ignored) {
                }
            }
            labels.add(label);
        }

        if (types.isEmpty()) {
            // Fallback to com.google if requested or default
            if (allowed == null || allowed.contains("com.google")) {
                returnAccountType("com.google");
                return;
            }
            setResult(RESULT_CANCELED);
            finish();
            return;
        }

        // Fast path: if only one account type (standard TV with Google), select immediately with zero extra click!
        if (types.size() == 1) {
            returnAccountType(types.get(0));
            return;
        }

        // Multiple authenticators installed: let user pick cleanly with D-Pad / Air Mouse
        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle("Konto hinzuf\u00fcgen")
                .setItems(labels.toArray(new String[0]), (dialog, which) -> returnAccountType(types.get(which)))
                .setOnCancelListener(dialog -> {
                    setResult(RESULT_CANCELED);
                    finish();
                })
                .show();
    }

    private void returnAccountType(String accountType) {
        Intent result = new Intent();
        result.putExtra(AccountManager.KEY_ACCOUNT_TYPE, accountType);
        setResult(RESULT_OK, result);
        finish();
    }
}
