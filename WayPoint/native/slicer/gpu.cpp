#include "slicer.hpp"
#ifdef __APPLE__
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl3.h>
#else
#include <GL/glew.h>
#include <GLFW/glfw3.h>
#endif
#include <algorithm>
#include <cmath>
#include <cstring>
#include <iostream>
#include <limits>
#include <stdexcept>
namespace wp {
namespace {
struct Context {
#ifdef __APPLE__
    CGLContextObj context=nullptr;
    Context() {
        CGLPixelFormatAttribute attrs[]={kCGLPFAOpenGLProfile,
            static_cast<CGLPixelFormatAttribute>(kCGLOGLPVersion_3_2_Core),
            kCGLPFAAccelerated,static_cast<CGLPixelFormatAttribute>(0)};
        CGLPixelFormatObj format=nullptr;GLint count=0;
        auto status=CGLChoosePixelFormat(attrs,&format,&count);
        if(status!=kCGLNoError||!format) throw std::runtime_error("No accelerated OpenGL 4.1 pixel format");
        status=CGLCreateContext(format,nullptr,&context);CGLDestroyPixelFormat(format);
        if(status!=kCGLNoError||!context) throw std::runtime_error("Cannot create offscreen OpenGL context");
        if(CGLSetCurrentContext(context)!=kCGLNoError) {CGLDestroyContext(context);throw std::runtime_error("Cannot make OpenGL context current");}
    }
    ~Context(){CGLSetCurrentContext(nullptr);CGLDestroyContext(context);}
#else
    GLFWwindow* window=nullptr;
    Context() {
        if(!glfwInit()) throw std::runtime_error("GLFW initialization failed; check GPU drivers/display session");
        glfwWindowHint(GLFW_VISIBLE,GLFW_FALSE);
        glfwWindowHint(GLFW_CONTEXT_VERSION_MAJOR,4);glfwWindowHint(GLFW_CONTEXT_VERSION_MINOR,1);
        glfwWindowHint(GLFW_OPENGL_PROFILE,GLFW_OPENGL_CORE_PROFILE);
        window=glfwCreateWindow(1,1,"WayPoint offscreen slicer",nullptr,nullptr);
        if(!window){glfwTerminate();throw std::runtime_error("OpenGL 4.1 context unavailable");}
        glfwMakeContextCurrent(window);glewExperimental=GL_TRUE;
        if(glewInit()!=GLEW_OK){glfwDestroyWindow(window);glfwTerminate();throw std::runtime_error("GLEW initialization failed");}
        while(glGetError()!=GL_NO_ERROR){}
    }
    ~Context(){glfwDestroyWindow(window);glfwTerminate();}
#endif
};
const char* vertex=R"GLSL(#version 410 core
flat out int sliceID;
void main() {
    sliceID=gl_InstanceID;
    vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);
    gl_Position=vec4(p*2.0-1.0,0,1);
})GLSL";
const char* geometry=R"GLSL(#version 410 core
layout(triangles) in;
layout(triangle_strip,max_vertices=3) out;
flat in int sliceID[];
flat out int layerIndex;
void main() {
    for(int i=0;i<3;++i) {
        gl_Layer=sliceID[0];layerIndex=sliceID[0];
        gl_Position=gl_in[i].gl_Position;EmitVertex();
    }
    EndPrimitive();
})GLSL";
const char* fragment=R"GLSL(#version 410 core
uniform samplerBuffer triangles;
uniform usamplerBuffer indices;
uniform int count;
uniform float baseZ, stepZ, spacing, x0, y0;
flat in int layerIndex;
uniform int width;
layout(location=0) out uint packed;
bool crosses(float a,float b,float v) { return (a<=v && b>v)||(b<=v && a>v); }
void main() {
    float plane=baseZ+(float(layerIndex)+.5)*stepZ;
    int word=int(gl_FragCoord.x), row=int(gl_FragCoord.y);
    float y=y0+float(row)*spacing;
    int valid=min(32,width-word*32);
    packed=0u;
    for(int i=0;i<count;++i) {
        int id=int(texelFetch(indices,i).r)*3;
        vec3 v[3];v[0]=texelFetch(triangles,id).xyz;
        v[1]=texelFetch(triangles,id+1).xyz;v[2]=texelFetch(triangles,id+2).xyz;
        vec2 s[2];int n=0;
        for(int e=0;e<3;++e) {
            vec3 a=v[e],b=v[(e+1)%3];
            if(crosses(a.z,b.z,plane)) {
                if(a.z>b.z){vec3 tmp=a;a=b;b=tmp;}
                if(n<2)s[n++]=a.xy+(b.xy-a.xy)*((plane-a.z)/(b.z-a.z));
            }
        }
        if(n!=2 || !crosses(s[0].y,s[1].y,y))continue;
        float hit=mix(s[0].x,s[1].x,(y-s[0].y)/(s[1].y-s[0].y));
        int bits=int(clamp(ceil((hit-x0)/spacing-float(word*32)),0.0,float(valid)));
        packed^=bits==32 ? 0xffffffffu : ((1u<<uint(bits))-1u);
    }
})GLSL";
void check(const char* what) {
    GLenum e=glGetError();if(e!=GL_NO_ERROR) throw std::runtime_error(std::string(what)+": OpenGL error "+std::to_string(e));
}
GLuint compile(GLenum type,const char* text) {
    GLuint s=glCreateShader(type);glShaderSource(s,1,&text,nullptr);glCompileShader(s);
    GLint ok=0;glGetShaderiv(s,GL_COMPILE_STATUS,&ok);
    if(!ok) {
        char log[4096];glGetShaderInfoLog(s,sizeof(log),nullptr,log);glDeleteShader(s);
        throw std::runtime_error(std::string("Shader compile failed: ")+log);
    }
    return s;
}
struct Slot { GLuint pbo=0;GLsync fence=nullptr;Job job{};uint64_t bytes=0; };
struct Renderer {
    GLuint program=0,vao=0,fbo=0,array=0,meshBuffer=0,meshTexture=0,idBuffer=0,idTexture=0;
    Slot slots[2];uint64_t submitted=0,consumed=0;uint32_t oldW=0,oldH=0,oldL=0;
    ~Renderer() {
        for(auto& s:slots){if(s.fence)glDeleteSync(s.fence);glDeleteBuffers(1,&s.pbo);}
        glDeleteBuffers(1,&meshBuffer);glDeleteBuffers(1,&idBuffer);
        glDeleteTextures(1,&array);glDeleteTextures(1,&meshTexture);glDeleteTextures(1,&idTexture);
        glDeleteFramebuffers(1,&fbo);glDeleteVertexArrays(1,&vao);if(program)glDeleteProgram(program);
    }
    void init(const Mesh& m,const Grid& g) {
        GLint major=0,minor=0;glGetIntegerv(GL_MAJOR_VERSION,&major);glGetIntegerv(GL_MINOR_VERSION,&minor);
        if(major<4||(major==4&&minor<1))throw std::runtime_error("OpenGL 4.1 required");
        GLint maxBuffer=0;glGetIntegerv(GL_MAX_TEXTURE_BUFFER_SIZE,&maxBuffer);
        if(checkedMul(m.triangles.size(),3)>uint64_t(maxBuffer)) throw std::runtime_error("Mesh exceeds GPU texture-buffer capacity; use --backend cpu");
        // Float geometry is origin-rebased. Reject grids where precision is inadequate.
        double precision=std::max({(m.hi.x-m.lo.x)/g.xy,(m.hi.y-m.lo.y)/g.xy,(m.hi.z-m.lo.z)/g.dz});
        if(precision>1048576) throw std::runtime_error("GPU grid exceeds float precision policy (2^20 samples per axis); use --backend cpu");
        GLuint vs=compile(GL_VERTEX_SHADER,vertex),fs=0,gs=0;
        try{fs=compile(GL_FRAGMENT_SHADER,fragment);gs=compile(GL_GEOMETRY_SHADER,geometry);}
        catch(...){glDeleteShader(vs);if(fs)glDeleteShader(fs);throw;}
        program=glCreateProgram();glAttachShader(program,vs);glAttachShader(program,gs);glAttachShader(program,fs);glLinkProgram(program);
        glDeleteShader(vs);glDeleteShader(gs);glDeleteShader(fs);GLint ok=0;glGetProgramiv(program,GL_LINK_STATUS,&ok);
        if(!ok) {char log[4096];glGetProgramInfoLog(program,sizeof(log),nullptr,log);throw std::runtime_error(std::string("Shader link failed: ")+log);}
        glUseProgram(program);
        glUniform1i(glGetUniformLocation(program,"triangles"),0);glUniform1i(glGetUniformLocation(program,"indices"),1);
        std::vector<std::array<float,4>> vertices;vertices.reserve(m.triangles.size()*3);
        for(const auto& t:m.triangles)for(auto v:t.v)vertices.push_back({float(v.x-g.origin.x),float(v.y-g.origin.y),float(v.z-g.origin.z),0});
        glGenBuffers(1,&meshBuffer);glBindBuffer(GL_TEXTURE_BUFFER,meshBuffer);
        glBufferData(GL_TEXTURE_BUFFER,GLsizeiptr(vertices.size()*sizeof(vertices[0])),vertices.data(),GL_STATIC_DRAW);
        glGenTextures(1,&meshTexture);glActiveTexture(GL_TEXTURE0);glBindTexture(GL_TEXTURE_BUFFER,meshTexture);
        glTexBuffer(GL_TEXTURE_BUFFER,GL_RGBA32F,meshBuffer);
        glGenBuffers(1,&idBuffer);glGenTextures(1,&idTexture);
        glGenVertexArrays(1,&vao);glBindVertexArray(vao);glGenFramebuffers(1,&fbo);glBindFramebuffer(GL_FRAMEBUFFER,fbo);
        glGenTextures(1,&array);glBindTexture(GL_TEXTURE_2D_ARRAY,array);
        glTexParameteri(GL_TEXTURE_2D_ARRAY,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D_ARRAY,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
        for(auto& s:slots)glGenBuffers(1,&s.pbo);
        glDisable(GL_DEPTH_TEST);glDisable(GL_BLEND);glDisable(GL_DITHER);
        glPixelStorei(GL_PACK_ALIGNMENT,4);check("GPU initialization");
        std::cerr<<"GPU: "<<glGetString(GL_RENDERER)<<" ("<<glGetString(GL_VERSION)<<")\n";
    }
    void drain(const Sink& sink) {
        Slot& s=slots[consumed%2];
        for(;;) {
            GLenum status=glClientWaitSync(s.fence,GL_SYNC_FLUSH_COMMANDS_BIT,100000000);
            if(status==GL_ALREADY_SIGNALED||status==GL_CONDITION_SATISFIED)break;
            if(status==GL_WAIT_FAILED)throw std::runtime_error("GPU readback fence failed");
        }
        glBindBuffer(GL_PIXEL_PACK_BUFFER,s.pbo);
        const void* data=glMapBufferRange(GL_PIXEL_PACK_BUFFER,0,GLsizeiptr(s.bytes),GL_MAP_READ_BIT);
        if(!data) throw std::runtime_error("Cannot map GPU readback buffer");
        std::vector<uint32_t> words(size_t(s.job.words()));std::memcpy(words.data(),data,size_t(s.bytes));
        if(!glUnmapBuffer(GL_PIXEL_PACK_BUFFER)) throw std::runtime_error("GPU readback buffer is corrupt");
        glDeleteSync(s.fence);s.fence=nullptr;glBindBuffer(GL_PIXEL_PACK_BUFFER,0);
        sink(s.job,words);++consumed;
    }
    void submit(const Job& job,const Grid& g,const Sink& sink) {
        if(submitted-consumed==2)drain(sink);
        Slot& slot=slots[submitted%2];slot.job=job;slot.job.ids.clear();
        GLint maxSize=0,maxLayers=0;glGetIntegerv(GL_MAX_TEXTURE_SIZE,&maxSize);glGetIntegerv(GL_MAX_ARRAY_TEXTURE_LAYERS,&maxLayers);
        uint32_t w=uint32_t(job.wordsPerRow());
        if(w>uint32_t(maxSize)||job.height>uint32_t(maxSize)||job.layers>uint32_t(maxLayers)) throw std::runtime_error("Tile/batch exceeds GPU limits; reduce --tile or --batch");
        glActiveTexture(GL_TEXTURE1);glBindBuffer(GL_TEXTURE_BUFFER,idBuffer);
        uint32_t dummy=0;
        glBufferData(GL_TEXTURE_BUFFER,GLsizeiptr(std::max<size_t>(1,job.ids.size())*4),job.ids.empty()?&dummy:job.ids.data(),GL_STREAM_DRAW);
        glBindTexture(GL_TEXTURE_BUFFER,idTexture);glTexBuffer(GL_TEXTURE_BUFFER,GL_R32UI,idBuffer);
        glUniform1i(glGetUniformLocation(program,"count"),GLint(job.ids.size()));
        glUniform1i(glGetUniformLocation(program,"width"),GLint(job.width));
        glUniform1f(glGetUniformLocation(program,"spacing"),float(g.xy));
        glUniform1f(glGetUniformLocation(program,"x0"),float((double(job.x)+.5)*g.xy));
        glUniform1f(glGetUniformLocation(program,"y0"),float((double(job.y)+.5)*g.xy));
        glBindTexture(GL_TEXTURE_2D_ARRAY,array);
        if(w!=oldW||job.height!=oldH||job.layers!=oldL) {
            glTexImage3D(GL_TEXTURE_2D_ARRAY,0,GL_R32UI,GLsizei(w),GLsizei(job.height),GLsizei(job.layers),0,GL_RED_INTEGER,GL_UNSIGNED_INT,nullptr);
            oldW=w;oldH=job.height;oldL=job.layers;
        }
        glViewport(0,0,GLsizei(w),GLsizei(job.height));glBindFramebuffer(GL_FRAMEBUFFER,fbo);
        glFramebufferTexture(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,array,0);
        if(glCheckFramebufferStatus(GL_FRAMEBUFFER)!=GL_FRAMEBUFFER_COMPLETE)throw std::runtime_error("Incomplete packed layered framebuffer");
        glUniform1f(glGetUniformLocation(program,"baseZ"),float(double(job.z)*g.dz));
        glUniform1f(glGetUniformLocation(program,"stepZ"),float(g.dz));
        glDrawArraysInstanced(GL_TRIANGLES,0,3,GLsizei(job.layers));
        glBindBuffer(GL_PIXEL_PACK_BUFFER,slot.pbo);
        uint64_t bytes=checkedMul(job.words(),4);
        if(bytes>uint64_t(std::numeric_limits<GLsizeiptr>::max()))throw std::runtime_error("Readback exceeds addressable GPU buffer size");
        if(slot.bytes!=bytes){glBufferData(GL_PIXEL_PACK_BUFFER,GLsizeiptr(bytes),nullptr,GL_STREAM_READ);slot.bytes=bytes;}
        // One asynchronous transfer for the complete packed layer array.
        glGetTexImage(GL_TEXTURE_2D_ARRAY,0,GL_RED_INTEGER,GL_UNSIGNED_INT,nullptr);
        slot.fence=glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE,0);
        if(!slot.fence)throw std::runtime_error("Cannot create GPU fence");
        glBindBuffer(GL_PIXEL_PACK_BUFFER,0);glFlush();check("Slice batch");++submitted;
    }
};
}
void sliceGPU(const Mesh& m,const Grid& g,const Config& c,const Sink& sink) {
    Context context;Renderer renderer;renderer.init(m,g);
    jobs(m,g,c,[&](const Job& job){renderer.submit(job,g,sink);});
    while(renderer.consumed<renderer.submitted)renderer.drain(sink);
}
}
