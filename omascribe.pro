QT += core gui concurrent widgets printsupport qml quick quickcontrols2 quickdialogs2 dbus network

CONFIG += c++17 release
TARGET = omascribe
TEMPLATE = app

HEADERS += \
    src/appversion.h \
    src/backend.h \
    src/controltransport.h \
    src/editorsession.h \
    src/markdownhighlighter.h \
    src/portalfilepicker.h \
    src/runtimeprofile.h \
    src/systemtheme.h \
    src/translator.h

SOURCES += \
    src/main.cpp \
    src/backend.cpp \
    src/controltransport.cpp \
    src/editorsession.cpp \
    src/markdownhighlighter.cpp \
    src/portalfilepicker.cpp \
    src/runtimeprofile.cpp \
    src/systemtheme.cpp \
    src/translator.cpp

RESOURCES += src/resources.qrc
