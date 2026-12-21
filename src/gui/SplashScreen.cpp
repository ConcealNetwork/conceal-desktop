// Copyright (c) 2011-2017 The Cryptonote developers
// Copyright (c) 2017-2018 The Circle Foundation & Conceal Devs
// Copyright (c) 2018-2023 Conceal Network & Conceal Devs

// Distributed under the MIT/X11 software license, see the accompanying
// file COPYING or http://www.opensource.org/licenses/mit-license.php.

#include "SplashScreen.h"

#include <QtWidgets>

#include "gui/EditableStyle.h"

SplashScreen::SplashScreen(QWidget* parent) : QWidget(parent)
{
  QFont splashFont;
  splashFont.setFamily("Arial");
  splashFont.setBold(true);
  splashFont.setPixelSize(9);
  splashFont.setStretch(125);

  image = new QLabel();
  image->setPixmap(QPixmap(":/images/splash"));
  image->setStyleSheet("background: transparent; border: none;");

  text = new QLabel();
  text->setAutoFillBackground(false);
  text->setStyleSheet("background: transparent; border: none; color: #aaa49d;");
  text->setText(QObject::tr("STARTING WALLET"));
  text->setAlignment(Qt::AlignCenter);
  text->setFont(splashFont);

  minimizeButton = new QPushButton();
  minimizeButton->setIcon(QIcon(":/icons/minimize"));
  minimizeButton->setStyleSheet("text-align: right; border: none; background: transparent;");

  connect(minimizeButton, SIGNAL(released()), this, SLOT(minimize()));

  layout = new QVBoxLayout();
  layout->addWidget(minimizeButton);
  layout->addWidget(image);
  layout->addWidget(text);
  setLayout(layout);

  setFixedSize(500, 325);
  setWindowFlags(Qt::Window | Qt::FramelessWindowHint);
  setWindowIcon(QIcon(":/images/conceal-logo"));
  WalletGui::EditableStyle::applyRoundedWindow(this, "#2f2c28");
}

void SplashScreen::centerOnScreen(QApplication* app)
{
  setGeometry(QStyle::alignedRect(
      Qt::LeftToRight, Qt::AlignCenter, size(), app->desktop()->availableGeometry()));
}

void SplashScreen::showMessage(const QString& message, Qt::Alignment alignment, const QColor& color)
{
  text->setAutoFillBackground(false);
  text->setStyleSheet(
      QString("background: transparent; border: none; color: %1;").arg(color.name()));
  text->setText(message);
  text->setAlignment(alignment);
}

// Qt's waitForWindowExposed() implementation from QSplashScreen
// https://code.qt.io/cgit/qt/qtbase.git/tree/src/widgets/widgets/qsplashscreen.cpp
inline static bool waitForWindowExposed(QWindow* window, int timeout = 1000)
{
  enum { TimeOutMs = 10 };
  QElapsedTimer timer;
  timer.start();
  while (!window->isExposed()) {
    const int remaining = timeout - int(timer.elapsed());
    if (remaining <= 0)
      break;
    QCoreApplication::processEvents(QEventLoop::AllEvents, remaining);
    QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
#if defined(Q_OS_WIN)
    Sleep(uint(TimeOutMs));
#else
    struct timespec ts = {TimeOutMs / 1000, (TimeOutMs % 1000) * 1000 * 1000};
    nanosleep(&ts, nullptr);
#endif
  }
  return window->isExposed();
}

/*!
    Makes the splash screen wait until the widget \a mainWin is displayed
    before calling close() on itself.
*/
// Qt's finish() implementation from QSplashScreen
// https://code.qt.io/cgit/qt/qtbase.git/tree/src/widgets/widgets/qsplashscreen.cpp
void SplashScreen::finish(QWidget* mainWin)
{
  if (mainWin) {
    if (!mainWin->windowHandle())
      mainWin->createWinId();
    waitForWindowExposed(mainWin->windowHandle());
  }
  close();
}

void SplashScreen::minimize()
{
  showMinimized();
}
