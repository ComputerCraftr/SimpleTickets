import js from "@eslint/js";
import prettier from "eslint-config-prettier";
import vue from "eslint-plugin-vue";
import ts from "typescript-eslint";

export default [
    js.configs.recommended,
    ...ts.configs.recommended,
    ...vue.configs["flat/essential"],
    {
        files: ["**/*.vue"],
        languageOptions: { parserOptions: { parser: ts.parser } },
        rules: { "vue/no-v-html": "error", "no-undef": "off" },
    },
    {
        files: ["**/*.ts", "**/*.vue", "**/*.mts"],
        languageOptions: {
            parserOptions: {
                project: "./tsconfig.eslint.json",
                extraFileExtensions: [".vue"],
                tsconfigRootDir: import.meta.dirname,
            },
        },
        rules: {
            "@typescript-eslint/no-unsafe-assignment": "error",
            "@typescript-eslint/no-unsafe-call": "error",
            "@typescript-eslint/no-unsafe-member-access": "error",
            "@typescript-eslint/no-unsafe-return": "error",
            "@typescript-eslint/no-unsafe-argument": "error",
            "@typescript-eslint/no-unsafe-function-type": "error",
        },
    },
    prettier,
];
