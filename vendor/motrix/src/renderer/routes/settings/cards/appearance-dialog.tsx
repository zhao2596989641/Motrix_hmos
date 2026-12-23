import { SettingsFormRow } from '@renderer/components/settings-kit/settings-form-row'
import { SettingsSelectTrigger } from '@renderer/components/settings-kit/settings-select-trigger'
import {
  useSettingsForm,
  useSettingsSubmit,
} from '@renderer/components/settings-kit/use-settings-form'
import {
  SettingsLoadStatus,
  useSettingsLoad,
} from '@renderer/components/settings-kit/use-settings-load'
import { Button } from '@renderer/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@renderer/components/ui/dialog'
import {
  Form,
  FormControl,
  FormDescription,
  FormField,
  FormLabel,
} from '@renderer/components/ui/form'
import {
  ScrollArea,
  ScrollAreaContent,
  ScrollAreaViewport,
  ScrollBar,
} from '@renderer/components/ui/scroll-area'
import {
  Select,
  SelectContent,
  SelectGroup,
  SelectItem,
  SelectValue,
} from '@renderer/components/ui/select'
import { Separator } from '@renderer/components/ui/separator'
import { Switch } from '@renderer/components/ui/switch'
import { useByteFormat } from '@renderer/hooks/use-byte-format'
import { pickDirty } from '@renderer/lib/form-utils'
import { isHarmonyShell } from '@renderer/lib/platform-actions'
import { saveSettings } from '@renderer/lib/settings-save'
import { useSidebarColorState } from '@renderer/lib/sidebar-color'
import { transport } from '@renderer/lib/transport'
import {
  isLanguagePreference,
  SUPPORTED_LOCALES,
} from '@shared/constants/locales'
import { DEFAULT_APP_SETTINGS } from '@shared/schemas'
import { resolveByteUnitSystem } from '@shared/schemas/byte-unit-system'
import type { MotrixAppSettings } from '@shared/types/settings'
import { useEffect } from 'react'
import { useTranslation } from 'react-i18next'
import type { SettingsCardDialogProps } from './card-types'
import { appearanceFormSchema } from './settings-form-schemas'
import { SidebarColorPicker } from './sidebar-color-picker'

type AppearanceFields = Pick<
  MotrixAppSettings,
  | 'theme'
  | 'sidebarColor'
  | 'reduceMotion'
  | 'hardwareAcceleration'
  | 'language'
  | 'byteUnitSystem'
  | 'traySpeedometer'
  | 'showDownloadProgress'
  | 'keepStatsBarVisible'
  | 'trayIconColor'
  | 'trayClickAction'
  | 'liquidGlassEffect'
>

// Source of truth: src/shared/schemas/app-settings.ts (DEFAULT_APP_SETTINGS).
// Defaults are sourced from the schema; the renderer mirrors the subset of
// fields it edits. Keep this Pick<> in sync if the schema fields change.
const DEFAULTS: AppearanceFields = {
  theme: DEFAULT_APP_SETTINGS.theme,
  sidebarColor: DEFAULT_APP_SETTINGS.sidebarColor,
  reduceMotion: DEFAULT_APP_SETTINGS.reduceMotion,
  hardwareAcceleration: DEFAULT_APP_SETTINGS.hardwareAcceleration,
  language: DEFAULT_APP_SETTINGS.language,
  byteUnitSystem: DEFAULT_APP_SETTINGS.byteUnitSystem,
  traySpeedometer: DEFAULT_APP_SETTINGS.traySpeedometer,
  showDownloadProgress: DEFAULT_APP_SETTINGS.showDownloadProgress,
  keepStatsBarVisible: DEFAULT_APP_SETTINGS.keepStatsBarVisible,
  trayIconColor: DEFAULT_APP_SETTINGS.trayIconColor,
  trayClickAction: DEFAULT_APP_SETTINGS.trayClickAction,
  liquidGlassEffect: DEFAULT_APP_SETTINGS.liquidGlassEffect,
}

const LANGUAGE_OPTIONS = SUPPORTED_LOCALES.map(({ code, nativeName }) => ({
  value: code,
  label: nativeName,
})) satisfies Array<{
  value: AppearanceFields['language']
  label: string
}>

export function AppearanceDialog({
  open,
  onClose,
  labelKey,
}: SettingsCardDialogProps) {
  const { t } = useTranslation()
  const languageOptions = [
    { value: 'system', label: t('settings.appearance.followSystem') },
    ...LANGUAGE_OPTIONS,
  ]
  const form = useSettingsForm<AppearanceFields>(appearanceFormSchema, DEFAULTS)

  const load = useSettingsLoad((all) => {
    if (!all?.app) throw new Error('Missing settings baseline')
    if (all?.app) {
      form.reset({
        theme: all.app.theme,
        sidebarColor: all.app.sidebarColor ?? DEFAULTS.sidebarColor,
        reduceMotion: all.app.reduceMotion ?? DEFAULTS.reduceMotion,
        hardwareAcceleration:
          all.app.hardwareAcceleration ?? DEFAULTS.hardwareAcceleration,
        language: all.app.language,
        byteUnitSystem: all.app.byteUnitSystem ?? DEFAULTS.byteUnitSystem,
        traySpeedometer: all.app.traySpeedometer,
        showDownloadProgress:
          all.app.showDownloadProgress ?? DEFAULTS.showDownloadProgress,
        keepStatsBarVisible:
          all.app.keepStatsBarVisible ?? DEFAULTS.keepStatsBarVisible,
        trayIconColor: all.app.trayIconColor ?? DEFAULTS.trayIconColor,
        trayClickAction:
          all.app.trayClickAction ?? DEFAULTS.trayClickAction,
        liquidGlassEffect: all.app.liquidGlassEffect,
      })
    }
  })

  const sidebarColor = form.watch('sidebarColor')
  const colorIsDirty = !!form.formState.dirtyFields.sidebarColor
  useEffect(() => {
    useSidebarColorState.setState({
      preview: open && colorIsDirty ? sidebarColor : null,
    })
    return () => useSidebarColorState.setState({ preview: null })
  }, [open, colorIsDirty, sidebarColor])

  const onSubmit = useSettingsSubmit(form, async (values) => {
    if (!load.ready) return
    const dirty = pickDirty(values, form.formState.dirtyFields)
    if (!dirty) {
      onClose()
      return
    }
    await saveSettings({ app: dirty })
    if (dirty.sidebarColor !== undefined) {
      useSidebarColorState.setState((state) => ({
        saved: dirty.sidebarColor,
        revision: state.revision + 1,
      }))
    }
    onClose()
  })

  const { formatByteUnit } = useByteFormat()
  const systemUnits = resolveByteUnitSystem(
    'system',
    transport.platform === 'web' ? navigator.platform : transport.platform
  )
  const byteUnitOptions = [
    {
      value: 'system',
      label: t('settings.appearance.byteUnitSystemDefault', {
        units: (systemUnits === 'binary'
          ? [formatByteUnit('MiB'), formatByteUnit('GiB')]
          : [formatByteUnit('MB'), formatByteUnit('GB')]
        ).join(', '),
      }),
    },
    {
      value: 'decimal',
      label: t('settings.appearance.byteUnitDecimal', {
        megabyte: formatByteUnit('MB'),
        gigabyte: formatByteUnit('GB'),
      }),
    },
    {
      value: 'binary',
      label: t('settings.appearance.byteUnitBinary', {
        megabyte: formatByteUnit('MiB'),
        gigabyte: formatByteUnit('GiB'),
      }),
    },
  ] satisfies Array<{
    value: AppearanceFields['byteUnitSystem']
    label: string
  }>

  const themeOptions = [
    {
      value: 'system',
      label: t('settings.appearance.themeAuto'),
    },
    {
      value: 'light',
      label: t('settings.appearance.themeLight'),
    },
    {
      value: 'dark',
      label: t('settings.appearance.themeDark'),
    },
  ] satisfies Array<{
    value: AppearanceFields['theme']
    label: string
  }>
  const isMac = transport.platform === 'darwin'
  const isWindows = transport.platform === 'win32'
  const isLinux = transport.platform === 'linux'
  // HarmonyOS 移植（r74）：鸿蒙壳的 transport.platform 恒为 'web'（HTTP/WS 传输），
  // 只能靠原生壳注入的 __MOTRIX_PLATFORM__ 识别。托盘图标颜色在鸿蒙上由 ArkTS 的
  // statusBarManager.updateStatusBarIcon 实现（见 entry/.../SystemTray.ets）。
  const isHarmony = isHarmonyShell()
  const trayIconColorOptions: Array<{
    value: AppearanceFields['trayIconColor']
    label: string
  }> = [
    {
      value: 'auto',
      label: t(
        // r78 按维护者要求恢复 r75 语义：鸿蒙上 auto 交给系统状态栏按壁纸/面板明暗
        // 自动挑 white/black 图标（跟随系统，不是应用主题）⇒ 文案用「跟随系统」。
        // 桌面平台仍用上游 trayIconColorAuto（「跟随应用主题」）。
        isHarmony
          ? 'settings.appearance.themeAuto'
          : 'settings.appearance.trayIconColorAuto'
      ),
    },
    { value: 'light', label: t('settings.appearance.trayIconColorLight') },
    { value: 'dark', label: t('settings.appearance.trayIconColorDark') },
    // HarmonyOS 移植（r75）：鸿蒙的 StatusBarIcon 可以显示彩色图——传入彩色图片即可
    // （上游 Windows 托盘就是彩色图标；Clash 鸿蒙版开 TUN 用渐变彩色图）。鸿蒙壳多给
    // 一个「彩色图标」选项，选它后 ArkTS 把 tray_colorful.png 填进 white/black 两个槽位。
    ...(isHarmony
      ? [
          {
            value: 'colorful' as const,
            label: t('settings.appearance.trayIconColorColorful'),
          },
        ]
      : []),
  ]
  // HarmonyOS 移植（r76）：托盘左键单击行为（上游没有该设置，按平台固定）。
  // 鸿蒙壳由 quickOperation 控制：panel=系统弹托盘面板；window=空 abilityName，
  // 点击交给 statusBarIconClick 事件直接唤回主窗口。
  const trayClickActionOptions = [
    {
      value: 'panel',
      label: t('settings.appearance.trayClickActionPanel'),
    },
    {
      value: 'window',
      label: t('settings.appearance.trayClickActionWindow'),
    },
  ] satisfies Array<{
    value: AppearanceFields['trayClickAction']
    label: string
  }>

  return (
    <Dialog
      open={open}
      onOpenChange={(v, details) => {
        if (!v) {
          if (form.formState.isSubmitting) details.cancel()
          else onClose()
        }
      }}
    >
      <DialogContent
        className="flex max-h-[85vh] flex-col gap-0 p-0 sm:max-w-[700px]"
        initialFocus={false}
      >
        <DialogHeader className="shrink-0 px-6 pt-6">
          <DialogTitle>{t(labelKey)}</DialogTitle>
          <DialogDescription>
            {t('settings.appearance.description')}
          </DialogDescription>
        </DialogHeader>

        <ScrollArea className="flex min-h-0 min-w-0 flex-1 flex-col">
          <ScrollAreaViewport
            tabIndex={-1}
            className="min-h-0 flex-1 overscroll-contain"
          >
            <ScrollAreaContent
              className="px-6 py-4"
              style={{ minWidth: '100%' }}
            >
              <SettingsLoadStatus {...load} />
              <Form {...form}>
                <form noValidate onSubmit={onSubmit}>
                  <fieldset
                    inert={!load.ready || form.formState.isSubmitting}
                    disabled={!load.ready || form.formState.isSubmitting}
                    className="min-w-0 space-y-4"
                  >
                    <h3 className="text-sm font-semibold">
                      {t('settings.appearance.themeAndEffects')}
                    </h3>
                    <FormField
                      control={form.control}
                      name="theme"
                      render={({ field }) => (
                        <SettingsFormRow>
                          <FormLabel>
                            {t('settings.appearance.theme')}
                          </FormLabel>
                          <FormControl>
                            <Select
                              items={themeOptions}
                              value={field.value}
                              onValueChange={(value) => {
                                if (value !== null) field.onChange(value)
                              }}
                            >
                              <SettingsSelectTrigger>
                                <SelectValue />
                              </SettingsSelectTrigger>
                              <SelectContent>
                                <SelectGroup>
                                  {themeOptions.map((option) => (
                                    <SelectItem
                                      key={option.value}
                                      value={option.value}
                                    >
                                      {option.label}
                                    </SelectItem>
                                  ))}
                                </SelectGroup>
                              </SelectContent>
                            </Select>
                          </FormControl>
                        </SettingsFormRow>
                      )}
                    />
                    <FormField
                      control={form.control}
                      name="sidebarColor"
                      render={({ field }) => (
                        <SettingsFormRow className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between sm:gap-4">
                          <FormLabel className="sm:pt-2">
                            {t('settings.appearance.sidebarColor')}
                          </FormLabel>
                          <FormControl>
                            <SidebarColorPicker
                              value={field.value}
                              onChange={field.onChange}
                              onBlur={field.onBlur}
                              disabled={
                                !load.ready || form.formState.isSubmitting
                              }
                            />
                          </FormControl>
                        </SettingsFormRow>
                      )}
                    />
                    <FormField
                      control={form.control}
                      name="reduceMotion"
                      render={({ field }) => (
                        <SettingsFormRow>
                          <div className="space-y-1">
                            <FormLabel>
                              {t('settings.appearance.reduceMotion')}
                            </FormLabel>
                            <FormDescription className="text-xs">
                              {t('settings.appearance.reduceMotionDesc')}
                            </FormDescription>
                          </div>
                          <FormControl>
                            <Switch
                              checked={field.value}
                              onCheckedChange={field.onChange}
                            />
                          </FormControl>
                        </SettingsFormRow>
                      )}
                    />
                    {isMac && (
                      <FormField
                        control={form.control}
                        name="liquidGlassEffect"
                        render={({ field }) => (
                          <SettingsFormRow>
                            <div className="space-y-1">
                              <FormLabel>
                                {t('settings.appearance.liquidGlassEffect')}
                              </FormLabel>
                              <FormDescription className="text-xs">
                                {t('settings.appearance.liquidGlassEffectDesc')}
                                {` ${t('settings.appearance.liquidGlassEffectMacDesc')}`}
                              </FormDescription>
                            </div>
                            <FormControl>
                              <Switch
                                checked={field.value}
                                onCheckedChange={field.onChange}
                              />
                            </FormControl>
                          </SettingsFormRow>
                        )}
                      />
                    )}
                    {transport.platform !== 'web' && (
                      <FormField
                        control={form.control}
                        name="hardwareAcceleration"
                        render={({ field }) => (
                          <SettingsFormRow>
                            <div className="space-y-1">
                              <FormLabel>
                                {t('settings.appearance.hardwareAcceleration')}
                              </FormLabel>
                              <FormDescription className="text-xs">
                                {t(
                                  'settings.appearance.hardwareAccelerationDesc'
                                )}
                              </FormDescription>
                            </div>
                            <FormControl>
                              <Switch
                                checked={field.value}
                                onCheckedChange={field.onChange}
                              />
                            </FormControl>
                          </SettingsFormRow>
                        )}
                      />
                    )}
                    <Separator className="my-4" />
                    <h3 className="text-sm font-semibold">
                      {t('settings.appearance.languageAndDisplay')}
                    </h3>
                    <FormField
                      control={form.control}
                      name="language"
                      render={({ field }) => (
                        <SettingsFormRow>
                          <FormLabel>
                            {t('settings.appearance.language')}
                          </FormLabel>
                          <FormControl>
                            <Select
                              items={languageOptions}
                              value={field.value}
                              onValueChange={(value) => {
                                if (isLanguagePreference(value))
                                  field.onChange(value)
                              }}
                            >
                              <SettingsSelectTrigger>
                                <SelectValue />
                              </SettingsSelectTrigger>
                              <SelectContent>
                                <SelectGroup>
                                  {languageOptions.map((option) => (
                                    <SelectItem
                                      key={option.value}
                                      value={option.value}
                                    >
                                      {option.label}
                                    </SelectItem>
                                  ))}
                                </SelectGroup>
                              </SelectContent>
                            </Select>
                          </FormControl>
                        </SettingsFormRow>
                      )}
                    />
                    <FormField
                      control={form.control}
                      name="byteUnitSystem"
                      render={({ field }) => (
                        <SettingsFormRow>
                          <div className="space-y-1">
                            <FormLabel>
                              {t('settings.appearance.byteUnitSystem')}
                            </FormLabel>
                            <FormDescription className="text-xs">
                              {t('settings.appearance.byteUnitSystemDesc')}
                            </FormDescription>
                          </div>
                          <FormControl>
                            <Select
                              items={byteUnitOptions}
                              value={field.value}
                              onValueChange={(value) => {
                                if (value !== null) field.onChange(value)
                              }}
                            >
                              <SettingsSelectTrigger>
                                <SelectValue />
                              </SettingsSelectTrigger>
                              <SelectContent>
                                <SelectGroup>
                                  {byteUnitOptions.map((option) => (
                                    <SelectItem
                                      key={option.value}
                                      value={option.value}
                                    >
                                      {option.label}
                                    </SelectItem>
                                  ))}
                                </SelectGroup>
                              </SelectContent>
                            </Select>
                          </FormControl>
                        </SettingsFormRow>
                      )}
                    />
                    <FormField
                      control={form.control}
                      name="keepStatsBarVisible"
                      render={({ field }) => (
                        <SettingsFormRow>
                          <div className="space-y-1">
                            <FormLabel>
                              {t('settings.appearance.keepStatsBarVisible')}
                            </FormLabel>
                            <FormDescription className="text-xs">
                              {t('settings.appearance.keepStatsBarVisibleDesc')}
                            </FormDescription>
                          </div>
                          <FormControl>
                            <Switch
                              checked={field.value}
                              onCheckedChange={field.onChange}
                            />
                          </FormControl>
                        </SettingsFormRow>
                      )}
                    />
                    {(isMac || isWindows || isLinux || isHarmony) && (
                      <>
                        <Separator className="my-4" />
                        <h3 className="text-sm font-semibold">
                          {t(
                            isMac
                              ? 'settings.appearance.dockAndMenuBar'
                              : isWindows
                                ? 'settings.appearance.taskbar'
                                : isHarmony
                                  ? 'settings.appearance.systemTray'
                                  : 'settings.appearance.menuBar'
                          )}
                        </h3>
                      </>
                    )}
                    {(isLinux || isHarmony) && (
                      <FormField
                        control={form.control}
                        name="trayIconColor"
                        render={({ field }) => (
                          <SettingsFormRow>
                            <div className="space-y-1">
                              <FormLabel>
                                {t('settings.appearance.trayIconColor')}
                              </FormLabel>
                              <FormDescription className="text-xs">
                                {t('settings.appearance.trayIconColorDesc')}
                              </FormDescription>
                            </div>
                            <FormControl>
                              <Select
                                items={trayIconColorOptions}
                                value={field.value}
                                onValueChange={(value) => {
                                  if (value !== null) field.onChange(value)
                                }}
                              >
                                <SettingsSelectTrigger>
                                  <SelectValue />
                                </SettingsSelectTrigger>
                                <SelectContent>
                                  <SelectGroup>
                                    {trayIconColorOptions.map((option) => (
                                      <SelectItem
                                        key={option.value}
                                        value={option.value}
                                      >
                                        {option.label}
                                      </SelectItem>
                                    ))}
                                  </SelectGroup>
                                </SelectContent>
                              </Select>
                            </FormControl>
                          </SettingsFormRow>
                        )}
                      />
                    )}
                    {isHarmony && (
                      <FormField
                        control={form.control}
                        name="trayClickAction"
                        render={({ field }) => (
                          <SettingsFormRow>
                            <div className="space-y-1">
                              <FormLabel>
                                {t('settings.appearance.trayClickAction')}
                              </FormLabel>
                              <FormDescription className="text-xs">
                                {t('settings.appearance.trayClickActionDesc')}
                              </FormDescription>
                            </div>
                            <FormControl>
                              <Select
                                items={trayClickActionOptions}
                                value={field.value}
                                onValueChange={(value) => {
                                  if (value !== null) field.onChange(value)
                                }}
                              >
                                <SettingsSelectTrigger>
                                  <SelectValue />
                                </SettingsSelectTrigger>
                                <SelectContent>
                                  <SelectGroup>
                                    {trayClickActionOptions.map((option) => (
                                      <SelectItem
                                        key={option.value}
                                        value={option.value}
                                      >
                                        {option.label}
                                      </SelectItem>
                                    ))}
                                  </SelectGroup>
                                </SelectContent>
                              </Select>
                            </FormControl>
                          </SettingsFormRow>
                        )}
                      />
                    )}
                    {(isMac || isWindows) && (
                      <FormField
                        control={form.control}
                        name="showDownloadProgress"
                        render={({ field }) => (
                          <SettingsFormRow>
                            <div className="space-y-1">
                              <FormLabel>
                                {t(
                                  isMac
                                    ? 'settings.appearance.dockProgress'
                                    : 'settings.appearance.taskbarProgress'
                                )}
                              </FormLabel>
                              <FormDescription className="text-xs">
                                {t(
                                  isMac
                                    ? 'settings.appearance.dockProgressDesc'
                                    : 'settings.appearance.taskbarProgressDesc'
                                )}
                              </FormDescription>
                            </div>
                            <FormControl>
                              <Switch
                                checked={field.value}
                                onCheckedChange={field.onChange}
                              />
                            </FormControl>
                          </SettingsFormRow>
                        )}
                      />
                    )}
                    {isMac && (
                      <FormField
                        control={form.control}
                        name="traySpeedometer"
                        render={({ field }) => (
                          <SettingsFormRow>
                            <div className="space-y-1">
                              <FormLabel>
                                {t('settings.appearance.traySpeedometer')}
                              </FormLabel>
                              <FormDescription className="text-xs">
                                {t('settings.appearance.traySpeedometerDesc')}
                              </FormDescription>
                            </div>
                            <FormControl>
                              <Switch
                                checked={field.value}
                                onCheckedChange={field.onChange}
                              />
                            </FormControl>
                          </SettingsFormRow>
                        )}
                      />
                    )}
                  </fieldset>
                </form>
              </Form>
            </ScrollAreaContent>
          </ScrollAreaViewport>
          <ScrollBar />
        </ScrollArea>

        <DialogFooter className="shrink-0 border-t border-border px-6 py-4">
          {form.formState.errors.root?.save && (
            <p role="alert" className="me-auto text-xs text-destructive">
              {form.formState.errors.root.save.message}
            </p>
          )}
          <Button
            type="button"
            variant="outline"
            size="sm"
            disabled={form.formState.isSubmitting}
            onClick={onClose}
          >
            {t('common.cancel')}
          </Button>
          <Button
            type="button"
            size="sm"
            onClick={onSubmit}
            disabled={!load.ready || form.formState.isSubmitting}
          >
            {t('common.save')}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}
