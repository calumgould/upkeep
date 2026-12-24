import semver from 'semver'

import type { Run } from '../types/run.ts'
import { check, json, object, packageName, run } from '../utils/core.ts'
import stableVersion from '../utils/stableVersion.ts'

import type { Checks } from './types/tools.ts'

const sdk = '57.0.0'
// SDK 57 native-modules and relatedPackages identify managed names, never fallback versions.
const managedPackages = new Set(
  `@babel/core @expo/config @expo/config-plugins @expo/dom-webview @expo/fingerprint
@expo/metro-config @expo/metro-runtime @expo/prebuild-config @expo/ui @expo/vector-icons
@react-native-async-storage/async-storage @react-native-community/datetimepicker
@react-native-community/netinfo @react-native-community/slider
@react-native-community/viewpager @react-native-masked-view/masked-view
@react-native-picker/picker @react-native-segmented-control/segmented-control
@sentry/react-native @shopify/flash-list @shopify/react-native-skia
@stripe/stripe-react-native @types/jest @types/react @types/react-dom babel-preset-expo
eslint-config-expo expo expo-analytics-amplitude expo-app-auth expo-app-loader-provider
expo-app-metrics expo-apple-authentication expo-application expo-asset expo-audio
expo-auth-session expo-background-fetch expo-background-task expo-battery expo-blur
expo-brightness expo-brownfield expo-build-properties expo-calendar expo-camera
expo-cellular expo-checkbox expo-clipboard expo-constants expo-contacts expo-crypto
expo-dev-client expo-device expo-document-picker expo-eas-client expo-file-system expo-font
expo-gl expo-glass-effect expo-google-app-auth expo-haptics expo-image expo-image-loader
expo-image-manipulator expo-image-picker expo-insights expo-intent-launcher expo-keep-awake
expo-linear-gradient expo-linking expo-live-photo expo-local-authentication
expo-localization expo-location expo-mail-composer expo-manifests expo-maps expo-mcp
expo-media-library expo-mesh-gradient expo-module-template expo-modules-autolinking
expo-modules-core expo-navigation-bar expo-network expo-notifications expo-observe
expo-print expo-router expo-screen-capture expo-screen-orientation expo-secure-store
expo-sensors expo-server expo-sharing expo-sms expo-speech expo-splash-screen expo-sqlite
expo-status-bar expo-store-review expo-symbols expo-system-ui expo-task-manager
expo-tracking-transparency expo-updates expo-video expo-video-thumbnails expo-web-browser
expo-widgets jest jest-expo lottie-react-native metro react react-dom react-native
react-native-bootsplash react-native-gesture-handler react-native-get-random-values
react-native-keyboard-controller react-native-maps react-native-pager-view
react-native-reanimated react-native-safe-area-context react-native-screens react-native-svg
react-native-view-shot react-native-web react-native-webview react-native-worklets
react-server-dom-webpack sentry-expo typescript unimodules-app-loader
unimodules-image-loader-interface`.split(/\s+/)
)

const metadata = (command: Run, endpoint: string) => {
  const { stdout } = command(
    'Read public Expo metadata',
    '/usr/bin/curl',
    [
      '-q',
      '--fail',
      '--silent',
      '--show-error',
      '--max-time',
      '30',
      '--proto',
      '=https',
      '--header',
      'Cache-Control: no-cache',
      '--write-out',
      '\n%{http_code}|%header{date}|%header{age}',
      `https://api.expo.dev/v2/${endpoint}`,
    ],
    { env: { HOME: '/' } }
  )
  const end = stdout.lastIndexOf('\n')
  const [status, date, age, extra] = stdout.slice(end + 1).split('|')
  check(
    end > 0 &&
      status === '200' &&
      extra === undefined &&
      new Date(date).toUTCString() === date &&
      Math.abs(Date.now() - Date.parse(date)) < 3_600_000 &&
      /^\d*$/.test(age) &&
      Number(age) < 3600,
    'Missing or stale Expo response'
  )
  const response = json(stdout.slice(0, end))
  check(!('errors' in response), 'Expo reported a metadata error')

  return response.data
}

// Expo metadata accepts only stable triples, with an optional caret or tilde.
const range = (value: unknown) => {
  check(typeof value === 'string', 'Invalid Expo version range')
  stableVersion(value.replace(/^[~^]/, ''))

  return value
}

export const satisfies = (current: string, expected: string) => {
  const installed = stableVersion(current)
  const minimum = stableVersion(expected.replace(/^[~^]/, ''))
  const change = semver.diff(installed, minimum)

  if (!change) {
    return true
  }

  if (change === 'major' || semver.lt(installed, minimum)) {
    return false
  }

  if (expected.startsWith('~')) {
    return change === 'patch'
  }

  return (
    expected.startsWith('^') && (minimum.major > 0 || (minimum.minor > 0 && change === 'patch'))
  )
}

export const expoVersions = (command: Run = run) => {
  const native = metadata(command, `sdks/${sdk}/native-modules`)
  check(Array.isArray(native), 'Missing Expo native modules')
  const versions = new Map<string, string>()

  for (const item of native) {
    const { sdkVersion, npmPackage: name, versionRange } = object(item)
    check(
      sdkVersion === sdk &&
        typeof name === 'string' &&
        packageName.test(name) &&
        !versions.has(name),
      'Unexpected Expo native module'
    )
    versions.set(name, range(versionRange))
  }

  // A partial response must not silently drop a managed dependency.
  const required = ['expo-asset', 'expo-font', 'react-native-screens']
  check(
    required.every((name) => versions.has(name)),
    'Incomplete Expo native module list'
  )

  const latest = object(metadata(command, 'versions/latest'))
  const release = object(object(latest.sdkVersions)[sdk])
  const related = object(release.relatedPackages)
  check(
    ['jest', 'typescript', '@babel/core', '@types/jest', '@types/react'].every((name) =>
      Object.hasOwn(related, name)
    ),
    'Incomplete Expo related packages'
  )

  for (const [name, value] of Object.entries(related)) {
    check(packageName.test(name), 'Invalid Expo package name')
    versions.set(name, range(value))
  }

  const expo = range(release.expoVersion)
  check(
    release.expoReactNativeTag === 'sdk-57' &&
      /^~57\.0\./.test(expo) &&
      satisfies(expo.slice(1), `~${sdk}`),
    'Unexpected Expo SDK metadata'
  )
  versions.set('expo', expo)
  versions.set('react', range(release.facebookReactVersion))
  versions.set('react-dom', range(release.facebookReactVersion))
  versions.set('react-native', range(release.facebookReactNativeVersion))

  return versions
}

export const checkExpo = (
  versions: Map<string, string>,
  manifest: string,
  deps: { name: string; current: string }[],
  checks: Checks
) => {
  const { expo } = json(manifest)
  const { install } = object(expo === undefined ? {} : expo)
  const { exclude = [] } = object(install === undefined ? {} : install)
  check(Array.isArray(exclude) && exclude.length === 0, 'Review changed Expo exclusions')
  const installed = new Map(deps.map(({ name, current }) => [name, current]))
  check(
    installed.size === deps.length && /^57\.0\.\d+$/.test(installed.get('expo') ?? ''),
    'Expected a standalone app on Expo SDK 57'
  )
  check(
    ['react', 'react-native'].every((name) => installed.has(name)),
    'Missing Expo platform dependency'
  )
  const checked = []
  const mismatches = []

  for (const [name, current] of installed) {
    const expected = versions.get(name)

    if (!expected) {
      check(!managedPackages.has(name), 'Incomplete Expo compatibility metadata')
      continue
    }

    checked.push({ name, current, expected })

    if (!satisfies(current, expected)) {
      mismatches.push(name)
    }
  }

  const result = mismatches.length ? 'failed' : 'passed'

  return {
    ...checks,
    [result]: [...checks[result], 'live Expo compatibility'],
    expo: { sdk, checked, mismatches },
  }
}
