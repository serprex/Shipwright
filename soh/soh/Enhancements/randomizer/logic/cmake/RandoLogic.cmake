include_guard(GLOBAL)

include(ExternalProject)
include(CMakeParseArguments)

# Creates:
#
#   <TARGET_PREFIX>-compiler
#       Builds the RandoLogicScript compiler.
#
#   <TARGET_PREFIX>-generate
#       Generates the requested transpiler output.
#
# The following variables are exported to the caller:
#
#   RLS_GENERATION_TARGET
#   RLS_COMPILER_TARGET
#   RLS_GENERATED_DIR
#   RLS_GENERATED_INCLUDE_DIRS
#   RLS_GENERATED_SOURCES
#   RLS_GENERATED_HEADERS
#   RLS_GENERATED_FILES
#
# Example:
#
#   rls_add_logic_generation(
#       LOGIC_DIR      "${CMAKE_CURRENT_SOURCE_DIR}"
#       COMPILER_DIR   "${CMAKE_CURRENT_SOURCE_DIR}/RandoLogicScript"
#       OUTPUT_DIR     "${CMAKE_CURRENT_SOURCE_DIR}/generated/soh"
#       TRANSPILER     "soh"
#       TARGET_PREFIX  "soh-rls"
#   )
#
function(rls_add_logic_generation)
    set(options)
    set(one_value_args
        LOGIC_DIR
        COMPILER_DIR
        OUTPUT_DIR
        TRACKER_OUTPUT_DIR
        TRANSPILER
        TARGET_PREFIX
    )
    set(multi_value_args)

    cmake_parse_arguments(
        RLS
        "${options}"
        "${one_value_args}"
        "${multi_value_args}"
        ${ARGN}
    )

    if(NOT RLS_LOGIC_DIR)
        message(FATAL_ERROR
            "rls_add_logic_generation requires LOGIC_DIR"
        )
    endif()

    if(NOT RLS_COMPILER_DIR)
        message(FATAL_ERROR
            "rls_add_logic_generation requires COMPILER_DIR"
        )
    endif()

    if(NOT RLS_OUTPUT_DIR)
        message(FATAL_ERROR
            "rls_add_logic_generation requires OUTPUT_DIR"
        )
    endif()

    if(NOT DEFINED RLS_TRANSPILER)
        set(RLS_TRANSPILER "soh_c")
    endif()
    if(NOT RLS_TRANSPILER STREQUAL "soh" AND NOT RLS_TRANSPILER STREQUAL "soh_c")
        message(FATAL_ERROR "Unsupported RLS transpiler '${RLS_TRANSPILER}'; expected soh or soh_c.")
    endif()

    if(NOT RLS_TARGET_PREFIX)
        set(RLS_TARGET_PREFIX "rls")
    endif()

    get_filename_component(
        RLS_LOGIC_DIR
        "${RLS_LOGIC_DIR}"
        ABSOLUTE
    )

    get_filename_component(
        RLS_COMPILER_DIR
        "${RLS_COMPILER_DIR}"
        ABSOLUTE
    )

    get_filename_component(
        RLS_OUTPUT_DIR
        "${RLS_OUTPUT_DIR}"
        ABSOLUTE
    )

    if(RLS_TRACKER_OUTPUT_DIR)
        get_filename_component(
            RLS_TRACKER_OUTPUT_DIR
            "${RLS_TRACKER_OUTPUT_DIR}"
            ABSOLUTE
        )
    endif()

    set(RLS_GENERATED_INCLUDE_DIRS "${RLS_OUTPUT_DIR}")

    set(RLS_MANIFEST "${RLS_LOGIC_DIR}/rls.json")

    if(NOT EXISTS "${RLS_MANIFEST}")
        message(FATAL_ERROR
            "RLS manifest was not found:\n"
            "  ${RLS_MANIFEST}"
        )
    endif()

    if(NOT EXISTS "${RLS_COMPILER_DIR}/CMakeLists.txt")
        message(FATAL_ERROR
            "The RandoLogicScript compiler source directory was not found:\n"
            "  ${RLS_COMPILER_DIR}\n"
            "\n"
            "Set SHIPWRIGHT_RLS_COMPILER_DIR or initialize submodules with:\n"
            "  git submodule update --init"
        )
    endif()

    set(
        RLS_COMPILER_TARGET
        "${RLS_TARGET_PREFIX}-compiler"
    )

    set(
        RLS_GENERATION_TARGET
        "${RLS_TARGET_PREFIX}-generate"
    )

    # Keep the compiler build isolated from the Shipwright target graph.
    # RLS currently defines generic target names such as "soh", so including
    # it with add_subdirectory() would conflict with Shipwright's executable.
    set(
        RLS_COMPILER_BUILD_DIR
        "${CMAKE_BINARY_DIR}/${RLS_TARGET_PREFIX}-compiler"
    )

    # A CMake build directory cannot be reused with another source checkout.
    if(NOT RLS_COMPILER_DIR STREQUAL "${RLS_LOGIC_DIR}/RandoLogicScript")
        string(SHA256 RLS_COMPILER_DIR_HASH "${RLS_COMPILER_DIR}")
        string(SUBSTRING "${RLS_COMPILER_DIR_HASH}" 0 16 RLS_COMPILER_DIR_HASH)
        string(APPEND RLS_COMPILER_BUILD_DIR "-${RLS_COMPILER_DIR_HASH}")
    endif()

    # RLS places the executable under console/. Multi-configuration
    # generators add the selected configuration as another directory.
    #
    # Do not test CMAKE_CONFIGURATION_TYPES here. Shipwright can set that
    # variable even when CMake is using a single-config generator such as
    # Ninja. Query the active generator directly instead.
    get_property(
        RLS_IS_MULTI_CONFIG
        GLOBAL
        PROPERTY GENERATOR_IS_MULTI_CONFIG
    )

    if(RLS_IS_MULTI_CONFIG)
        set(
            RLS_COMPILER_EXECUTABLE
            "${RLS_COMPILER_BUILD_DIR}/console/Release/RandoLogicScript${CMAKE_EXECUTABLE_SUFFIX}"
        )
    else()
        set(
            RLS_COMPILER_EXECUTABLE
            "${RLS_COMPILER_BUILD_DIR}/console/RandoLogicScript${CMAKE_EXECUTABLE_SUFFIX}"
        )
    endif()

    # Build the compiler in Release regardless of Shipwright's current
    # configuration. The compiler is a build-time host tool, not part of the
    # shipped application.
    ExternalProject_Add(
        "${RLS_COMPILER_TARGET}"

        SOURCE_DIR
            "${RLS_COMPILER_DIR}"

        PREFIX
            "${RLS_COMPILER_BUILD_DIR}-prefix"

        BINARY_DIR
            "${RLS_COMPILER_BUILD_DIR}"

        CMAKE_ARGS
            "-DBUILD_TESTING=OFF"
            "-DRLS_STATIC_MSVC_RUNTIME=ON"
            "-DCMAKE_BUILD_TYPE=Release"

        BUILD_COMMAND
            "${CMAKE_COMMAND}"
            --build <BINARY_DIR>
            --config Release
            --target RandoLogicScript

        BUILD_BYPRODUCTS
            "${RLS_COMPILER_EXECUTABLE}"

        INSTALL_COMMAND
            ""

        # Invoke the native build tool whenever the compiler target is needed.
        # The native build system remains incremental, so unchanged RLS
        # compiler sources are not recompiled.
        BUILD_ALWAYS
            TRUE

        CONFIGURE_HANDLED_BY_BUILD
            TRUE

        EXCLUDE_FROM_ALL
            TRUE

        USES_TERMINAL_CONFIGURE
            TRUE

        USES_TERMINAL_BUILD
            TRUE
    )

    message(
        STATUS
        "RLS compiler executable: ${RLS_COMPILER_EXECUTABLE}"
    )

    # CONFIGURE_DEPENDS makes CMake reconfigure if a new logic file is added.
    file(
        GLOB_RECURSE
        RLS_LOGIC_INPUTS
        CONFIGURE_DEPENDS
        LIST_DIRECTORIES FALSE

        "${RLS_LOGIC_DIR}/src/*.rls"
        "${RLS_LOGIC_DIR}/stdlib/*.rls"
    )
    file(GLOB RLS_ROOT_INPUTS CONFIGURE_DEPENDS LIST_DIRECTORIES FALSE "${RLS_LOGIC_DIR}/*.rls")
    list(APPEND RLS_LOGIC_INPUTS ${RLS_ROOT_INPUTS} "${RLS_MANIFEST}")

    # Make also needs a file dependency to notice a changed generation command.
    set(RLS_GENERATION_CONFIG "${CMAKE_CURRENT_BINARY_DIR}/${RLS_TARGET_PREFIX}-generation.txt")
    file(GENERATE OUTPUT "${RLS_GENERATION_CONFIG}"
        CONTENT "${RLS_TRANSPILER}\n${RLS_COMPILER_EXECUTABLE}\n")

    set(
        RLS_GENERATED_HEADERS
        "${RLS_OUTPUT_DIR}/functions.gen.h"
        "${RLS_OUTPUT_DIR}/regions.gen.h"
    )

    set(
        RLS_GENERATED_SOURCES
        "${RLS_OUTPUT_DIR}/regions.gen.cpp"
    )

    set(RLS_CPP_FUNCTIONS "${RLS_OUTPUT_DIR}/functions.gen.cpp")
    set(RLS_C_HEADER "${RLS_OUTPUT_DIR}/logic.gen.h")
    set(RLS_C_SOURCE "${RLS_OUTPUT_DIR}/logic.gen.c")
    if(RLS_TRANSPILER STREQUAL "soh_c")
        list(APPEND RLS_GENERATED_HEADERS "${RLS_C_HEADER}")
        list(APPEND RLS_GENERATED_SOURCES "${RLS_C_SOURCE}")
        set(RLS_STALE_OUTPUTS "${RLS_CPP_FUNCTIONS}")
    else()
        list(APPEND RLS_GENERATED_SOURCES "${RLS_CPP_FUNCTIONS}")
        set(RLS_STALE_OUTPUTS "${RLS_C_HEADER}" "${RLS_C_SOURCE}")
    endif()

    set(
        RLS_GENERATED_FILES
        ${RLS_GENERATED_HEADERS}
        ${RLS_GENERATED_SOURCES}
    )

    add_custom_command(
        OUTPUT
            ${RLS_GENERATED_FILES}

        COMMAND
            "${CMAKE_COMMAND}" -E make_directory "${RLS_OUTPUT_DIR}"

        COMMAND
            "${CMAKE_COMMAND}" -E rm -f ${RLS_STALE_OUTPUTS}

        COMMAND
            "${RLS_COMPILER_EXECUTABLE}"
            --project "${RLS_MANIFEST}"
            --transpiler "${RLS_TRANSPILER}"
            --output "${RLS_OUTPUT_DIR}"

        DEPENDS
            "${RLS_COMPILER_TARGET}"
            "${RLS_COMPILER_EXECUTABLE}"
            "${RLS_GENERATION_CONFIG}"
            ${RLS_LOGIC_INPUTS}

        WORKING_DIRECTORY
            "${RLS_LOGIC_DIR}"

        COMMENT
            "Generating ${RLS_TRANSPILER} randomizer logic with RandoLogicScript"

        COMMAND_EXPAND_LISTS
        VERBATIM
    )

    if(RLS_TRACKER_OUTPUT_DIR)
        set(RLS_TRACKER_HEADER "${RLS_TRACKER_OUTPUT_DIR}/logic_tracker.gen.h")
        set(RLS_TRACKER_SOURCE "${RLS_TRACKER_OUTPUT_DIR}/logic_tracker.gen.cpp")

        add_custom_command(
            OUTPUT
                "${RLS_TRACKER_HEADER}"
                "${RLS_TRACKER_SOURCE}"

            COMMAND
                "${CMAKE_COMMAND}" -E make_directory "${RLS_TRACKER_OUTPUT_DIR}"

            COMMAND
                "${RLS_COMPILER_EXECUTABLE}"
                --project "${RLS_MANIFEST}"
                --transpiler soh_tracker
                --output "${RLS_TRACKER_OUTPUT_DIR}"

            DEPENDS
                "${RLS_COMPILER_TARGET}"
                "${RLS_COMPILER_EXECUTABLE}"
                "${RLS_GENERATION_CONFIG}"
                ${RLS_LOGIC_INPUTS}

            WORKING_DIRECTORY
                "${RLS_LOGIC_DIR}"

            COMMENT
                "Generating soh_tracker expressions with RandoLogicScript"

            COMMAND_EXPAND_LISTS
            VERBATIM
        )

        list(APPEND RLS_GENERATED_HEADERS "${RLS_TRACKER_HEADER}")
        list(APPEND RLS_GENERATED_SOURCES "${RLS_TRACKER_SOURCE}")
        list(APPEND RLS_GENERATED_FILES "${RLS_TRACKER_HEADER}" "${RLS_TRACKER_SOURCE}")
        list(APPEND RLS_GENERATED_INCLUDE_DIRS "${RLS_TRACKER_OUTPUT_DIR}")
    endif()

    add_custom_target(
        "${RLS_GENERATION_TARGET}"
        DEPENDS ${RLS_GENERATED_FILES}
    )

    set_source_files_properties(
        ${RLS_GENERATED_FILES}
        PROPERTIES GENERATED TRUE
    )

    source_group(
        "Generated Files\\RandoLogicScript"
        FILES ${RLS_GENERATED_FILES}
    )

    set(
        RLS_GENERATION_TARGET
        "${RLS_GENERATION_TARGET}"
        PARENT_SCOPE
    )

    set(
        RLS_COMPILER_TARGET
        "${RLS_COMPILER_TARGET}"
        PARENT_SCOPE
    )

    set(
        RLS_COMPILER_EXECUTABLE
        "${RLS_COMPILER_EXECUTABLE}"
        PARENT_SCOPE
    )

    set(
        RLS_GENERATED_DIR
        "${RLS_OUTPUT_DIR}"
        PARENT_SCOPE
    )

    set(
        RLS_GENERATED_INCLUDE_DIRS
        "${RLS_GENERATED_INCLUDE_DIRS}"
        PARENT_SCOPE
    )

    set(
        RLS_GENERATED_SOURCES
        "${RLS_GENERATED_SOURCES}"
        PARENT_SCOPE
    )

    set(
        RLS_GENERATED_HEADERS
        "${RLS_GENERATED_HEADERS}"
        PARENT_SCOPE
    )

    set(
        RLS_GENERATED_FILES
        "${RLS_GENERATED_FILES}"
        PARENT_SCOPE
    )
endfunction()