from conan import ConanFile
from conan.tools.cmake import CMake, CMakeToolchain, cmake_layout

class TensorCoreConan(ConanFile):
    name = "tensor_core"
    version = "1.2.0"
    package_type = "shared-library"
    settings = "os", "arch", "compiler", "build_type"
    exports_sources = "core/*"

    def layout(self):
        cmake_layout(self, src_folder="core")

    def generate(self):
        tc = CMakeToolchain(self)
        tc.generate()

    def build(self):
        cmake = CMake(self)
        cmake.configure()
        cmake.build()

    def package(self):
        cmake = CMake(self)
        cmake.install()

    def package_info(self):
        self.cpp_info.libs = ["tensor_core"]
