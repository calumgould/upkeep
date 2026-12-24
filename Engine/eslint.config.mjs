import js from '@eslint/js'
import stylistic from '@stylistic/eslint-plugin'
import { defineConfig, globalIgnores } from 'eslint/config'
import importX from 'eslint-plugin-import-x'
import tseslint from 'typescript-eslint'

const controlFlow = ['if', 'for', 'while', 'do', 'switch', 'try']

export default defineConfig(globalIgnores(['dist/', 'coverage/', '.yarn/']), {
  files: ['**/*.{js,mjs,ts}'],
  extends: [js.configs.recommended, tseslint.configs.recommended],
  languageOptions: {
    parserOptions: {
      projectService: { allowDefaultProject: ['eslint.config.mjs'] },
      tsconfigRootDir: import.meta.dirname,
    },
  },
  plugins: { '@stylistic': stylistic, 'import-x': importX },
  settings: {
    'import-x/internal-regex': '^#src/',
  },
  rules: {
    curly: ['error', 'all'],
    eqeqeq: 'error',
    'prefer-const': 'error',
    'no-var': 'error',
    'no-restricted-syntax': [
      'error',
      { selector: 'ImportExpression', message: 'Use static imports.' },
    ],
    // Input validators explicitly reject control characters in paths, diffs and prompts.
    'no-control-regex': 'off',
    '@typescript-eslint/no-unused-vars': ['error', { ignoreRestSiblings: true }],
    '@typescript-eslint/no-deprecated': 'error',
    '@stylistic/brace-style': ['error', '1tbs', { allowSingleLine: false }],
    '@stylistic/max-statements-per-line': ['error', { max: 1 }],
    '@stylistic/padding-line-between-statements': [
      'error',
      { blankLine: 'always', prev: '*', next: [...controlFlow, 'return'] },
      { blankLine: 'always', prev: [...controlFlow, 'multiline-block-like', 'import'], next: '*' },
      { blankLine: 'any', prev: 'import', next: 'import' },
      { blankLine: 'any', prev: ['case', 'default'], next: ['case', 'default'] },
    ],
    'import-x/no-duplicates': 'error',
    'import-x/order': [
      'error',
      {
        groups: ['builtin', 'external', 'internal', 'parent', 'sibling', 'index'],
        alphabetize: { order: 'asc', caseInsensitive: true },
        'newlines-between': 'always',
      },
    ],
  },
})
