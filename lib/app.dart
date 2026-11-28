import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'config/routes/app_router.dart';
import 'config/themes/app_theme.dart';
import 'core/services/ad_service.dart';
import 'features/theme/bloc/theme_bloc.dart';
import 'features/theme/bloc/theme_state.dart';

class FinCalcProApp extends StatefulWidget {
  const FinCalcProApp({Key? key}) : super(key: key);

  @override
  State<FinCalcProApp> createState() => _FinCalcProAppState();
}

class _FinCalcProAppState extends State<FinCalcProApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      AdService.instance.onAppPaused();
    } else if (state == AppLifecycleState.resumed) {
      AdService.instance.onAppResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ThemeBloc, ThemeState>(
      builder: (context, themeState) {
        ThemeMode themeMode = ThemeMode.dark;
        if (themeState is ThemeLight) {
          themeMode = ThemeMode.light;
        } else if (themeState is ThemeDark) {
          themeMode = ThemeMode.dark;
        }

        return MaterialApp.router(
          title: 'FeroCalc',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: themeMode,
          routerConfig: appRouter,
        );
      },
    );
  }
}
